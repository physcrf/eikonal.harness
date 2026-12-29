;;;; recovery-turn.lisp --- RH2.1's end-to-end turn recovery cases.
;;;;
;;;; The unit tests in native/tools pin the policy decisions; these drive a real
;;;; agent through RUN-TURN with a scripted adapter, a registered tool, and the
;;;; production loop, so what is asserted is the turn the user would see.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

(defun recovered-tool-agent (ctx id adapter calls &optional (counter (make-array 1 :initial-element 0)))
  "Register a tool named `flaky' whose first CALLS invocations fail transiently.

COUNTER counts the body invocations, so a case can assert the retry happened even
though a retry does not add another model-facing tool/call."
  (tool-runtime-register
   (tools-of ctx) ctx
   (define-content-tool-fixture
    (list :name "flaky"
          :description "fails transiently once"
          :parameters +empty-object+
          :execute (lambda (args exec)
                     (declare (ignore args exec))
                     (incf (aref counter 0))
                     (when (<= (aref counter 0) calls)
                       (error (make-llm-error "transient transport failure"
                                              "TIMEOUT")))
                     (vector (list :type :text :text "recovered"))))))
  (plugin-agent ctx id adapter))

(test a-transient-tool-failure-is-retried-once-and-the-turn-completes
  ;; RH2.1 验收①：transient 工具错误由 :retry-transient 策略重试一次后成功，
  ;; 回合正常完成——不是把 canonical error 交给模型。
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (tool-call-response "c1" "flaky" +empty-object+)
                                 (text-response "done"))))
         (ctx (plugin-ctx))
         (counter (make-array 1 :initial-element 0))
         (agent (recovered-tool-agent ctx "recovery-transient" adapter 1 counter)))
    (multiple-value-bind (session end)
        (eikonal.harness.boot.turn:run-turn
         agent "go"
         :recovery-policy (make-instance 'eikonal.harness.native.tools:retry-transient-policy))
      (is (eq :completed (getf (getf end :reason) :kind)))
      ;; The body ran twice inside one tool call: a retry does not fabricate a
      ;; second model-facing call the model never asked for.
      (is (= 2 (aref counter 0)))
      (is (= 1 (count :tool/call (event-types session))))
      (is (not (result-error-p session "c1"))))))

(test fail-fast-keeps-the-canonical-tool-failure
  ;; 默认策略（= 不装 handler）下，失败结果照旧交给模型，行为不变。
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (tool-call-response "c1" "flaky" +empty-object+)
                                 (text-response "saw the error"))))
         (ctx (plugin-ctx))
         (counter (make-array 1 :initial-element 0))
         (agent (recovered-tool-agent ctx "recovery-fail-fast" adapter 1 counter)))
    (multiple-value-bind (session end)
        (eikonal.harness.boot.turn:run-turn
         agent "go"
         :recovery-policy (make-instance 'eikonal.harness.native.tools:fail-fast-policy))
      (is (eq :completed (getf (getf end :reason) :kind)))
      (is (= 1 (count :tool/call (event-types session))))
      (is (= 1 (aref counter 0)))
      (is (result-error-p session "c1")))))

(test a-crashed-model-call-leaves-a-closed-balanaced-turn
  ;; RH2.1 验收③：回合中途的模型崩溃不能留下半个回合 —— turn/end 一定落行，
  ;; step/start 与 step/end 配平，重放看到的是一个闭合的失败回合。
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (failed-response "provider down"
                                                  "SERVICE_UNAVAILABLE"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "recovery-crash" adapter)))
    (multiple-value-bind (session end)
        (eikonal.harness.boot.turn:run-turn
         agent "go"
         :recovery-policy (make-instance 'eikonal.harness.native.tools:fail-fast-policy))
      (is (eq :error (getf (getf end :reason) :kind)))
      (let ((types (event-types session)))
        (is (= (count :step/start types) (count :step/end types)))
        (is (eq :turn/end (car (last types))))
        (is (not (member :tool/call types)))))))

;;; ---------------------------------------------------------------------------
;;; HN1.2: model-request and budget recovery as a host policy
;;; ---------------------------------------------------------------------------

(defun recovery-event (session)
  "The first `:turn/recovery' event in SESSION, decoded, or NIL."
  (find :turn/recovery (eikonal.harness.native.session:session-events
                        session 0 nil :decode t)
        :key #'event-type))

(test no-recovery-policy-keeps-budget-and-model-defaults
  ;; Without a policy the harness installs no handler: the budget still ends
  ;; the turn and a provider failure still projects its canonical chunk.
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (tool-call-response "c1" "flaky" +empty-object+)
                                 (text-response "unused"))))
         (ctx (plugin-ctx))
         (agent (recovered-tool-agent ctx "recovery-default-budget" adapter 0)))
    (multiple-value-bind (session end)
        (eikonal.harness.boot.turn:run-turn agent "go" :max-steps 1)
      (is (eq :budget (getf (getf end :reason) :kind)))
      (is (null (find :turn/recovery (event-types session))))))
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (failed-response "down" "SERVICE_UNAVAILABLE"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "recovery-default-model" adapter)))
    (multiple-value-bind (session end)
        (eikonal.harness.boot.turn:run-turn agent "go")
      (is (eq :error (getf (getf end :reason) :kind)))
      (is (null (find :turn/recovery (event-types session)))))))

(test a-transient-model-failure-is-retried-and-recorded
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (failed-response "hiccup" "TIMEOUT")
                                 (text-response "recovered"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "recovery-model-retry" adapter)))
    (multiple-value-bind (session end)
        (eikonal.harness.boot.turn:run-turn
         agent "go"
         :recovery-policy (make-instance 'eikonal.harness.native.tools:retry-transient-policy))
      (is (eq :completed (getf (getf end :reason) :kind)))
      (is (= 2 (length (mock-adapter-requests adapter))))
      (let ((event (recovery-event session)))
        (is (not (null event)))
        (is (equal "model-request" (getf (event-data event) :kind)))
        (is (equal "RETRY-MODEL-REQUEST" (getf (event-data event) :decision)))
        (is (eql 0 (getf (event-data event) :attempt)))))))

(test fail-fast-policy-records-its-decline
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (failed-response "down" "SERVICE_UNAVAILABLE"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "recovery-model-fail-fast" adapter)))
    (multiple-value-bind (session end)
        (eikonal.harness.boot.turn:run-turn
         agent "go"
         :recovery-policy (make-instance 'eikonal.harness.native.tools:fail-fast-policy))
      (is (eq :error (getf (getf end :reason) :kind)))
      (let ((event (recovery-event session)))
        (is (not (null event)))
        (is (equal "model-request" (getf (event-data event) :kind)))
        (is (equal "FAIL-FAST" (getf (event-data event) :decision)))))))

(defclass continue-budget-policy (eikonal.harness.native.tools:recovery-policy)
  ()
  (:documentation "Raise a max-steps budget by one when the policy is asked."))

(defmethod eikonal.harness.native.tools:decide-turn-budget-recovery
    ((policy continue-budget-policy) condition &optional attempt)
  (declare (ignore attempt))
  (let ((reason (turn-budget-exhausted-reason condition)))
    (when (eq (getf reason :budget) :max-steps)
      (values :continue (list :max-steps (1+ (getf reason :limit)))))))

(test a-budget-exhausted-turn-continues-when-the-policy-extends-it
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (tool-call-response "c1" "flaky" +empty-object+)
                                 (text-response "done"))))
         (ctx (plugin-ctx))
         (agent (recovered-tool-agent ctx "recovery-budget-policy" adapter 0)))
    (multiple-value-bind (session end)
        (eikonal.harness.boot.turn:run-turn
         agent "go"
         :max-steps 1
         :recovery-policy (make-instance 'continue-budget-policy))
      (is (eq :completed (getf (getf end :reason) :kind)))
      (is (= 2 (count :step/start (event-types session))))
      (let ((event (recovery-event session)))
        (is (not (null event)))
        (is (equal "turn-budget" (getf (event-data event) :kind)))
        (is (equal "CONTINUE-TURN" (getf (event-data event) :decision)))
        (is (eql 0 (getf (event-data event) :attempt)))))))

(test a-host-handler-can-continue-a-budget-without-a-policy
  ;; The condition and restart are public harness vocabulary: a host that binds
  ;; its own handler reaches CONTINUE-TURN with no policy object at all.
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (tool-call-response "c1" "flaky" +empty-object+)
                                 (text-response "done"))))
         (ctx (plugin-ctx))
         (agent (recovered-tool-agent ctx "recovery-budget-handler" adapter 0)))
    (multiple-value-bind (session end)
        (eikonal.harness.boot.turn:run-turn
         agent "go"
         :max-steps 1
         ;; HN1.5.3: the turn runs on the agent thread, so a host handler travels
         ;; with the turn through :turn-wrapper instead of binding around the call.
         :turn-wrapper
         (lambda (thunk)
           (handler-bind
               ((turn-budget-exhausted
                  (lambda (condition)
                    (declare (ignore condition))
                    (invoke-restart 'continue-turn :max-steps 2))))
             (funcall thunk))))
      (is (eq :completed (getf (getf end :reason) :kind)))
      (is (= 2 (count :step/start (event-types session))))
      ;; No policy wrapper was installed, so the host owns the audit row.
      (is (null (find :turn/recovery (event-types session)))))))
