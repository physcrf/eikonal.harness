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
