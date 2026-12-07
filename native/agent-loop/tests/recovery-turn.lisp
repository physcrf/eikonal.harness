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
