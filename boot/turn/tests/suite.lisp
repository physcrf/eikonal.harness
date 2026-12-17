;;;; suite.lisp --- the shared turn API's contract
;;;;
;;;; These checks pin the embedding surface a co-resident host depends on: the
;;;; exported names really are functions, and preset validation states what it
;;;; accepts and refuses.  The turn itself (tree + agent + model) is exercised by
;;;; the boot driver suites, which drive this same API through a scripted
;;;; adapter; here the checks need no tree.

(in-package #:eikonal.harness.boot.turn/tests)

(def-suite turn-suite
  :description "The shared turn API: its exports and preset validation.")

(in-suite turn-suite)

(test the-embedding-api-is-exported
  (dolist (name '("NORMALIZE-AGENT-PRESET" "CREATE-AGENT" "RESUME-AGENT"
                  "RUN-TURN" "TURN-METRICS" "LAST-TURN-CHECKPOINT"
                  "TURN-TRANSCRIPT" "SESSION-ANSWER"))
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.boot.turn)
      (is (not (null symbol)))
      (is (eq status :external))
      ;; An exported name is only a contract if it also names a function.
      (is (fboundp symbol)))))

(test turn-reason-is-about-the-call-s-turn
  ;; RF1.7 ③：run-turn 的第二值必须是**本次调用**的 turn/end，没开回合就是 NIL，
  ;; 不能是上一个回合的 reason（TURN-METRICS 的 :TURN 过滤同理）。
  (let ((session (eikonal.harness.native.session:session-create "turn-reason-probe")))
    (eikonal.harness.native.session:session-append
     session :turn/start (list :turn 1))
    (eikonal.harness.native.session:session-append
     session :turn/end (list :turn 1 :reason (list :kind :completed)))
    (let ((events (eikonal.harness.native.session:session-events
                   session 0 nil :decode t)))
      (is (equal '(:kind :completed)
                 (getf (eikonal.harness.boot.turn::%turn-end-for events 1)
                       :reason)))
      (is (null (eikonal.harness.boot.turn::%turn-end-for events 2)))
      (is (= 1 (eikonal.harness.boot.turn::%last-turn-number events)))
      (is (null (eikonal.harness.boot.turn:turn-metrics session events :turn 2)))
      (is (equal '(:kind :completed)
                 (getf (eikonal.harness.boot.turn:turn-metrics session events :turn 1)
                       :reason))))))

(test a-turn-job-validates-budgets-before-it-spawns-a-thread
  ;; The thread has no watcher when the caller is an event loop, so a bad budget
  ;; must be the caller's synchronous error, not a condition nobody reads.
  (signals error
    (eikonal.harness.boot.turn:start-turn nil "x" :max-steps 0)))

(test a-turn-job-carries-a-turn-failure-back-through-wait
  (let ((job (eikonal.harness.boot.turn:start-turn :not-an-agent "x")))
    (is (eikonal.harness.boot.turn:turn-job-p job))
    (is (eq :not-an-agent (eikonal.harness.boot.turn:turn-job-agent job)))
    ;; NIL is not an agent: RUN-TURN signals, and WAIT re-signals on the caller's
    ;; thread instead of leaving the failure on the worker.
    (signals error (eikonal.harness.boot.turn:turn-job-wait job))
    (is (eikonal.harness.boot.turn:turn-job-done-p job))))

(test zero-budgets-are-refused-before-the-agent-is-touched
  ;; RF1.7 ②：max-steps 0 不再是「跑一个 0 步的回合、把 prompt 留在 inbox」，
  ;; 而是在碰 agent 之前拒绝（下面的 AGENT 是 NIL，参数检查必须先发生）。
  (signals error
    (eikonal.harness.boot.turn:run-turn nil "x" :max-steps 0))
  (signals error
    (eikonal.harness.boot.turn:run-turn nil "x" :max-wall-ms 0))
  (signals error
    (eikonal.harness.boot.turn:run-turn nil "x" :max-tokens -1))
  ;; 正数预算能过检查（仍然会因为 agent 是 NIL 报错，但不是 budget 的错）。
  (handler-case
      (eikonal.harness.boot.turn:run-turn nil "x" :max-steps 1)
    (error (condition)
      (is (not (search "MAX-STEPS must be"
                       (princ-to-string condition)))))))

(test budget-continuation-needs-remaining-limit-and-a-budget-stop
  ;; 只有「还有额度」且回合以 :budget 收尾才续下一回合；0/NIL 上限等于不续。
  (is (eikonal.harness.boot.turn::budget-continue-p 0 2 '(:kind :budget)))
  (is (not (eikonal.harness.boot.turn::budget-continue-p 2 2 '(:kind :budget))))
  (is (not (eikonal.harness.boot.turn::budget-continue-p 0 2 '(:kind :completed))))
  (is (not (eikonal.harness.boot.turn::budget-continue-p 0 0 '(:kind :budget))))
  ;; 负的上限在碰 agent 之前拒绝（NIL agent 证明检查先发生）。
  (signals error
    (eikonal.harness.boot.turn:run-turn nil "x" :budget-continue-limit -1)))

(test the-turn-step-budget-is-exported
  (multiple-value-bind (symbol status)
      (find-symbol "*TURN-MAX-STEPS*" '#:eikonal.harness.native.agent-loop)
    (is (not (null symbol)))
    (is (eq status :external))
    ;; Default is unbounded: existing callers must not acquire a cap.
    (is (null (symbol-value symbol))))
  (multiple-value-bind (symbol status)
      (find-symbol "*TURN-MAX-WALL-MS*" '#:eikonal.harness.native.agent-loop)
    (is (not (null symbol)))
    (is (eq status :external))
    (is (null (symbol-value symbol))))
  (multiple-value-bind (symbol status)
      (find-symbol "*TURN-MAX-TOKENS*" '#:eikonal.harness.native.agent-loop)
    (is (not (null symbol)))
    (is (eq status :external))
    (is (null (symbol-value symbol))))
  (dolist (name '("*TURN-MAX-COST*" "*TURN-PRICES*"))
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.native.agent-loop)
      (is (not (null symbol)))
      (is (eq status :external))
      (is (null (symbol-value symbol))))))

(test the-first-exhausted-budget-is-the-reason
  (let ((eikonal.harness.native.agent-loop:*turn-max-steps* 2)
        (eikonal.harness.native.agent-loop:*turn-max-wall-ms* nil))
    (is (equal '(:kind :budget :budget :max-steps :limit 2)
               (eikonal.harness.native.agent-loop::%turn-budget-reason 0 2))))
  (let ((eikonal.harness.native.agent-loop:*turn-max-steps* 2)
        (eikonal.harness.native.agent-loop:*turn-max-wall-ms* 1))
    ;; Steps win when both are exhausted: the turn/end reason must be one item.
    (is (equal '(:kind :budget :budget :max-steps :limit 2)
               (eikonal.harness.native.agent-loop::%turn-budget-reason 0 2))))
  (let ((eikonal.harness.native.agent-loop:*turn-max-steps* nil)
        (eikonal.harness.native.agent-loop:*turn-max-wall-ms* 0))
    (let ((reason (eikonal.harness.native.agent-loop::%turn-budget-reason 0 0)))
      (is (eq :budget (getf reason :kind)))
      (is (eq :max-wall-ms (getf reason :budget)))
      (is (integerp (getf reason :elapsed))))))

(test usage-is-priced-per-million-tokens
  (let ((usage (list :input-tokens 1000000 :output-tokens 500000
                     :cache-read-tokens 200000 :cache-write-tokens 100000))
        (prices (list :input 1.0 :output 2.0 :cache-read 0.5 :cache-write 4.0)))
    ;; 1 + 1 + 0.1 + 0.4
    (is (< (abs (- 2.5 (eikonal.harness.native.agent-loop:turn-usage-cost
                       usage prices)))
           1d-9)))
  (is (zerop (eikonal.harness.native.agent-loop:turn-usage-cost nil '(:input 1))))
  (is (zerop (eikonal.harness.native.agent-loop:turn-usage-cost
              '(:input-tokens 10) nil))))

(test recorded-usage-is-summed-per-turn
  (let* ((ctx (host:make-context))
         (_ (eikonal.harness.test-support.session-testkit:mount-native-session ctx))
         (store (host:context-get ctx eikonal.harness.native.session:+sessions-service-name+))
         (session (eikonal.harness.native.session:session-store-create
                   store ctx "budget-test")))
    (eikonal.harness.native.session:session-append
     session :assistant/message
     (list :turn 1 :usage (list :input-tokens 10 :output-tokens 5)
           :message (eikonal.harness.native.llm:create-assistant-message
                     (vector (list :type :text :text "one")) "mock" "m"))
     :surface-op :append)
    (eikonal.harness.native.session:session-append
     session :assistant/message
     (list :turn 2 :usage (list :input-tokens 20 :output-tokens 7
                                :cache-read-tokens 2 :cache-write-tokens 1)
           :message (eikonal.harness.native.llm:create-assistant-message
                     (vector (list :type :text :text "two")) "mock" "m"))
     :surface-op :append)
    (is (= 15 (eikonal.harness.native.agent-loop::%turn-used-tokens session 1)))
    (is (= 30 (eikonal.harness.native.agent-loop::%turn-used-tokens session 2)))
    (is (= 0 (eikonal.harness.native.agent-loop::%turn-used-tokens session 3)))))

(test a-turn-checkpoint-marker-is-readable
  (let* ((ctx (host:make-context))
         (_ (eikonal.harness.test-support.session-testkit:mount-native-session ctx))
         (store (host:context-get ctx eikonal.harness.native.session:+sessions-service-name+))
         (session (eikonal.harness.native.session:session-store-create
                   store ctx "checkpoint-test")))
    (eikonal.harness.native.session:session-append
     session :turn/checkpoint (list :reason :pre-turn))
    (is (equal '(:reason :pre-turn) (last-turn-checkpoint session)))
    (let ((seq (last-turn-checkpoint-seq session)))
      (is (integerp seq))
      (eikonal.harness.native.session:session-append
       session :turn/start (list :turn 1))
      (let ((child (rollback-to-checkpoint
                    store ctx session seq "checkpoint-child")))
        (is (equal "checkpoint-child"
                   (eikonal.harness.native.session:session-id child)))
        (is (equal '(:reason :pre-turn) (last-turn-checkpoint child)))
        (is (not (find :turn/start
                       (eikonal.harness.native.session:session-events
                        child 0 nil :decode t)
                       :key #'eikonal.harness.native.session:event-type)))
        (is (find :turn/start
                  (eikonal.harness.native.session:session-events
                   session 0 nil :decode t)
                  :key #'eikonal.harness.native.session:event-type))))))

;;; ---------------------------------------------------------------------------
;;; The main agent's preset
;;; ---------------------------------------------------------------------------

(defparameter +config+ (list :provider "deepseek" :model "deepseek-chat"))

(test an-absent-preset-leaves-the-deployment-route-alone
  ;; NIL must reproduce exactly what the driver passed before presets existed.
  (let ((normalized (normalize-agent-preset nil +config+)))
    (is (null (getf normalized :id)))
    (is (null (getf normalized :meta)))
    (is (equal (list :provider "deepseek" :model "deepseek-chat")
               (getf normalized :options)))))

(test a-preset-overrides-the-route-and-records-its-id
  (let ((normalized (normalize-agent-preset
                     (list :id "standard" :model "deepseek-reasoner" :max-tokens 4096)
                     +config+)))
    (is (equal "standard" (getf normalized :id)))
    ;; The id travels to the session header, which is how a reader learns the preset later.
    (is (equal "standard" (getf (getf normalized :meta) :agent-preset)))
    (is (equal "deepseek-reasoner" (getf (getf normalized :options) :model)))
    ;; The provider the preset did not state keeps coming from the deployment.
    (is (equal "deepseek" (getf (getf normalized :options) :provider)))
    (is (= 4096 (getf (getf normalized :options) :max-tokens)))))

(test a-preset-must-state-an-id
  (is (search "must state a non-empty :id string"
              (eikonal.harness.util.test-support:refusal-of
               (lambda () (normalize-agent-preset (list :model "m") +config+)))))
  (is (search "must state a non-empty :id string"
              (eikonal.harness.util.test-support:refusal-of
               (lambda () (normalize-agent-preset (list :id 42) +config+))))))

(test an-unknown-preset-key-is-refused-by-name
  ;; A typo must fail here, not by silently leaving the model on the wrong route.
  (let ((message (eikonal.harness.util.test-support:refusal-of
                  (lambda () (normalize-agent-preset
                              (list :id "standard" :temprature 0.2) +config+)))))
    ;; The report prints symbols the way the reader does, so the comparison is case-insensitive.
    (let ((folded (string-upcase message)))
      (is (search ":TEMPRATURE IS NOT ONE OF" folded))
      (is (search ":REASONING-EFFORT" folded)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests turn-suite "Harness turn API")
