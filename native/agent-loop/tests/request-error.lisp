;;;; request-error.lisp --- what a failed model request offers, and to whom
;;;;
;;;; One test per upstream `it' in `request-error.spec.ts'.  The subject is the
;;;; `agent/request-error' waterfall: a failure that happens while dispatching the
;;;; request itself never reaches it, a failure the model reported can be answered
;;;; with a retry from a listener, and neither a cancellation nor a listener that
;;;; throws can be overridden by that answer.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A failed call is scripted as a signalling entry
;;;;     The original's `fail' helper throws from the async generator, and its
;;;;     runtime normalizes that into a terminal error finish.  Here the scripted
;;;;     entry signals, and this port's runtime normalizes an adapter failure into
;;;;     the same terminal error finish; the failure reaches the driver through the
;;;;     same event either way.  The fixture is `FAILED-RESPONSE' in the suite.
;;;;
;;;;   No `whenIdle' to await
;;;;     `followup' drives the turn to the end before it answers, so every case
;;;;     reads the log and the recorded events after the send returns.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

(defun request-header-reasons (session)
  "The reason every request/header SESSION logged was opened with, in order."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) :request/header)
          collect (getf (event-data event) :reason)))

;;; ---------------------------------------------------------------------------
;;; What the event is offered, and what its answer can do
;;; ---------------------------------------------------------------------------

(test does-not-offer-middleware-failures-to-request-recovery
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "unused"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "request-error-narrow" adapter))
         (recoveries 0))
    (context-on ctx :agent/request
                (lambda (payload next)
                  (declare (ignore payload next))
                  (error (make-llm-error "middleware failed" "MIDDLEWARE"))))
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore payload next))
                  (incf recoveries)
                  nil))
    (agent-followup agent (user-text "go"))
    ;; The middleware failure is not the model's failure: no request was made, and
    ;; the recovery listener was never asked.
    (is (zerop recoveries))
    (is (zerop (length (mock-adapter-requests adapter))))))

(test lets-each-failed-request-return-a-retry-action-before-its-turn-closes
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (failed-response "busy" "RATE_LIMIT")
                                               (failed-response "unavailable"
                                                                "SERVICE_UNAVAILABLE")
                                               (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "request-error-retry" adapter))
         (seen '())
         (policies '())
         (statuses '()))
    (context-on ctx :agent/status
                (lambda (payload)
                  (when (eq (getf payload :agent) agent)
                    (push (getf payload :status) statuses))))
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore next))
                  (is (eq agent (getf payload :agent)))
                  (push (list :turn (getf payload :turn)
                              :step (getf payload :step)
                              :code (getf (getf payload :failure) :code))
                        seen)
                  (push (getf payload :retry-policy) policies)
                  (list :kind :retry)))
    (agent-followup agent (user-text "go"))
    ;; Both failures were offered to the same turn and step, and the retry the
    ;; listener answered with is what carried the turn on to the third call.
    (is (same '((:turn 1 :step 1 :code "RATE_LIMIT")
                (:turn 1 :step 1 :code "SERVICE_UNAVAILABLE"))
              (reverse seen)))
    (is (= 1 (count :turn/start (event-types (agent-session agent)))))
    (is (same '(:normal :normal)
              (mapcar (lambda (policy) (getf policy :mode)) (reverse policies))))
    (is (same '(:running :idle) (reverse statuses)))
    (is (same '(:initial) (request-header-reasons (agent-session agent))))))

(test lets-cancellation-win-over-a-retry-action
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (failed-response "busy" "RATE_LIMIT")
                                               (text-response "unused"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "request-error-cancel" adapter)))
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore next))
                  (agent-cancel (getf payload :agent) (list :kind :user))
                  (list :kind :retry)))
    (agent-followup agent (user-text "go"))
    ;; The retry answer cannot outrun the cancellation the same listener made: the
    ;; driver re-checks the signal before it acts on the answer.
    (is (= 1 (length (mock-adapter-requests adapter))))
    (is (= 1 (count :turn/start (event-types (agent-session agent)))))
    (is (same '((:kind :aborted :reason (:kind :user)))
              (turn-end-reasons (agent-session agent))))))

(test does-not-retry-when-the-recovery-listener-fails-before-returning-its-action
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (failed-response "busy" "RATE_LIMIT")
                                               (text-response "unused"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "request-error-recovery-failed" adapter)))
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore payload next))
                  (error "recovery failed")))
    (agent-followup agent (user-text "go"))
    ;; A listener that fails instead of answering leaves the failure standing, and
    ;; the turn closes as the model error it was.
    (is (= 1 (length (mock-adapter-requests adapter))))
    (is (= 1 (count :turn/start (event-types (agent-session agent)))))
    (is (eq :error (getf (first (turn-end-reasons (agent-session agent))) :kind)))))
