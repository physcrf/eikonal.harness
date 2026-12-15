;;;; budget.lisp --- the turn budget boundaries stop before another request (RH1.1)

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

(defun last-turn-end-reason (agent)
  "The data of AGENT's last :turn/end event."
  (let ((reason nil))
    (loop for event across (session-events (agent-session agent) 0 nil :decode t)
          when (eq (event-type event) :turn/end)
            do (setf reason (getf (event-data event) :reason)))
    reason))

(test max-steps-zero-stops-before-the-first-request
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "done"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "budget-steps" adapter)))
    (let ((*turn-max-steps* 0))
      (agent-followup agent (user-text "go")))
    (let ((reason (last-turn-end-reason agent)))
      (is (eq :budget (getf reason :kind)))
      (is (eq :max-steps (getf reason :budget)))
      (is (= 0 (getf reason :limit)))
      (is (null (first-request adapter))))))

(test max-wall-zero-stops-before-the-first-request
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "done"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "budget-wall" adapter)))
    (let ((*turn-max-wall-ms* 0))
      (agent-followup agent (user-text "go")))
    (let ((reason (last-turn-end-reason agent)))
      (is (eq :budget (getf reason :kind)))
      (is (eq :max-wall-ms (getf reason :budget)))
      (is (null (first-request adapter))))))

(test max-tokens-zero-stops-before-the-first-request
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "done"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "budget-tokens" adapter)))
    (let ((*turn-max-tokens* 0))
      (agent-followup agent (user-text "go")))
    (let ((reason (last-turn-end-reason agent)))
      (is (eq :budget (getf reason :kind)))
      (is (eq :max-tokens (getf reason :budget)))
      (is (= 0 (getf reason :limit)))
      (is (= 0 (getf reason :used)))
      (is (null (first-request adapter))))))

(test max-cost-zero-stops-before-the-first-request
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "done"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "budget-cost" adapter)))
    (let ((*turn-max-cost* 0)
          (*turn-prices* (list :input 1.0 :output 1.0)))
      (agent-followup agent (user-text "go")))
    (let ((reason (last-turn-end-reason agent)))
      (is (eq :budget (getf reason :kind)))
      (is (eq :max-cost (getf reason :budget)))
      (is (zerop (getf reason :limit)))
      (is (zerop (getf reason :used)))
      (is (null (first-request adapter))))))

(test one-hundred-scripted-turns-all-close
  ;; RH1.1 fuzz: 100 turns, each one text-only step. No turn may be unbounded
  ;; or leave the driver holding a queued message.
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (loop repeat 100
                                               collect (text-response "ok"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "fuzz-100" adapter)))
    (dotimes (i 100)
      (agent-followup agent (user-text (format nil "turn ~d" i))))
    (let ((reasons '()))
      (loop for event across (session-events (agent-session agent) 0 nil :decode t)
            when (eq (event-type event) :turn/end)
              do (push (getf (event-data event) :reason) reasons))
      (is (= 100 (length reasons)) "every turn closes exactly once")
      (is (every (lambda (reason) (eq :completed (getf reason :kind))) reasons)
          "text-only turns complete")
      (is (zerop (length (inbox-next-step (agent-inbox agent))))
          "the inbox is empty after the fuzz"))))

(test a-queued-turn-runs-its-own-turn-wrapper
  ;; RF1.7 remainder: the recovery policy travels with the queued message as an
  ;; opaque turn wrapper.  The first turn's adapter queues a second message with
  ;; its own wrapper; the driver must call that wrapper around the queued turn,
  ;; not rely on the caller's dynamic scope (which is gone by then).
  (let* ((wrapper-calls 0)
         (agent nil)
         (adapter (make-instance
                   'mock-adapter
                   :script
                   (list (lambda (options)
                           (declare (ignore options))
                           (let ((queued (user-text "queued")))
                             (agent-register-turn-options
                              agent queued
                              (list :turn-wrapper
                                    (lambda (thunk)
                                      (incf wrapper-calls)
                                      (funcall thunk))))
                             (agent-followup agent queued))
                           (text-response "first"))
                         (text-response "second"))))
         (ctx (plugin-ctx)))
    (setf agent (plugin-agent ctx "queued-wrapper" adapter))
    (agent-followup agent (user-text "first"))
    (is (= 1 wrapper-calls))
    (is (= 2 (length (turn-end-reasons (agent-session agent)))))))
