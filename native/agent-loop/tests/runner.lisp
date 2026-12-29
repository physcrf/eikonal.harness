;;;; runner.lisp --- the agent thread and its command mailbox
;;;;
;;;; HN1.5: these cases pin the mailbox contract the execution model rests on:
;;;; work runs on the agent's thread in submission order, a rejection travels
;;;; back to the waiter without killing the thread, a bounded wait leaves the
;;;; ticket intact, and stopping drops queued work.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

(test runner-calls-run-on-the-runner-thread
  (let* ((agent (stub-agent "runner-thread"))
         (runner (ensure-agent-runner agent)))
    (unwind-protect
         (let* ((ticket (agent-runner-call runner
                                           (lambda ()
                                             (eikonal.harness.threads:current-thread))))
                (thread (agent-runner-thread runner)))
           (multiple-value-bind (settled values)
               (agent-ticket-wait ticket)
             (is (not (null settled)))
             (is (eq thread (first values)))))
      (agent-runner-stop runner))))

(test runner-calls-run-in-submission-order
  (let* ((agent (stub-agent "runner-order"))
         (runner (ensure-agent-runner agent))
         (lock (eikonal.harness.threads:make-mutex :name "runner order"))
         (seen '()))
    (unwind-protect
         (let ((tickets
                 (loop for number below 24
                       collect (let ((n number))
                                 (agent-runner-call
                                  runner
                                  (lambda ()
                                    (eikonal.harness.threads:with-mutex (lock)
                                      (push n seen))))))))
           (dolist (ticket tickets)
             (multiple-value-bind (settled values)
                 (agent-ticket-wait ticket)
               (declare (ignore values))
               (is (not (null settled)))))
           (is (equal (loop for number below 24 collect number)
                      (nreverse seen))))
      (agent-runner-stop runner))))

(test a-rejected-call-reaches-the-waiter-and-leaves-the-thread-running
  (let* ((agent (stub-agent "runner-error"))
         (runner (ensure-agent-runner agent)))
    (unwind-protect
         (let ((ticket (agent-runner-call runner
                                          (lambda () (error "runner boom")))))
           (signals error (agent-ticket-wait ticket))
           (is (agent-ticket-done-p ticket))
           ;; The thread survived the failure and still serves later work.
           (let ((next (agent-runner-call runner (lambda () :ok))))
             (multiple-value-bind (settled values)
                 (agent-ticket-wait next)
               (is (not (null settled)))
               (is (eq :ok (first values))))))
      (agent-runner-stop runner))))

(test waiting-for-a-ticket-times-out-without-stopping-it
  (let* ((agent (stub-agent "runner-timeout"))
         (runner (ensure-agent-runner agent))
         (gate (eikonal.harness.threads:make-semaphore :name "runner gate")))
    (unwind-protect
         (let ((ticket
                 (agent-runner-call
                  runner
                  (lambda ()
                    (eikonal.harness.threads:wait-on-semaphore gate :timeout 2)
                    :released))))
           (multiple-value-bind (settled values)
               (agent-ticket-wait ticket :timeout 0.05)
             (declare (ignore values))
             (is (not settled)))
           (is (not (agent-ticket-done-p ticket)))
           ;; Releasing the gate lets the blocked thunk finish, and the same
           ;; ticket may be waited again.
           (eikonal.harness.threads:signal-semaphore gate)
           (multiple-value-bind (settled values)
               (agent-ticket-wait ticket :timeout 2)
             (is (not (null settled)))
             (is (eq :released (first values)))))
      (agent-runner-stop runner))))

(test stopping-drops-pending-commands-and-rejects-their-tickets
  (let* ((agent (stub-agent "runner-stop"))
         (runner (ensure-agent-runner agent))
         (started (eikonal.harness.threads:make-semaphore :name "runner started"))
         (gate (eikonal.harness.threads:make-semaphore :name "runner stop gate")))
    (unwind-protect
         (let* ((running (agent-runner-call
                          runner
                          (lambda ()
                            (eikonal.harness.threads:signal-semaphore started)
                            (eikonal.harness.threads:wait-on-semaphore gate :timeout 2)
                            :first)))
                (pending nil))
           (is (eikonal.harness.threads:wait-on-semaphore started :timeout 2))
           (setf pending (agent-runner-call runner (lambda () :second)))
           ;; No drain: the queued :second is dropped and its ticket rejected.
           (agent-runner-stop runner :wait nil)
           (signals error (agent-ticket-wait pending))
           (eikonal.harness.threads:signal-semaphore gate)
           (multiple-value-bind (settled values)
               (agent-ticket-wait running :timeout 2)
             (is (not (null settled)))
             (is (eq :first (first values)))))
      (agent-runner-stop runner))))

(test input-commands-are-taken-ahead-of-queued-calls
  ;; The pump lifts :STEER/:INJECT/:CANCEL out of the queue while a :CALL is
  ;; running, leaving later calls in submission order.  A threadless runner
  ;; makes the partition observable without racing the scheduler.
  (let* ((agent (stub-agent "runner-partition"))
         (runner (eikonal.harness.native.agent-loop::%make-agent-runner
                  agent "runner partition"))
         (call (eikonal.harness.native.agent-loop::make-agent-command
                :call :payload (lambda () :x)))
         (steer (eikonal.harness.native.agent-loop::make-agent-command
                 :steer :payload :m))
         (inject (eikonal.harness.native.agent-loop::make-agent-command
                  :inject :payload :m)))
    (setf (eikonal.harness.native.agent-loop::agent-runner-commands runner)
          (list call steer inject))
    (is (equal (list steer inject)
               (eikonal.harness.native.agent-loop::%runner-take-inputs runner)))
    (is (equal (list call)
               (eikonal.harness.native.agent-loop::agent-runner-commands
                runner)))))

(test a-mailbox-steer-reaches-a-turn-running-on-the-agent-thread
  ;; The driver pumps the mailbox at step boundaries, so a steer submitted while
  ;; a step is running reaches the next step of the same turn instead of waiting
  ;; for the turn to finish.
  (let* ((ctx (plugin-ctx))
         (agent nil)
         (runner nil)
         (adapter
           (make-instance
            'mock-adapter
            :script
            (list (lambda (options)
                    (declare (ignore options))
                    (agent-runner-steer runner
                                        (user-text "steered from the mailbox"))
                    (text-response "done"))
                  (text-response "after steer")))))
    (setf agent (plugin-agent ctx "runner-steer" adapter)
          runner (ensure-agent-runner agent))
    (unwind-protect
         (let ((ticket
                 (agent-runner-call
                  runner
                  (lambda ()
                    (agent-followup agent (user-text "start"))))))
           (multiple-value-bind (settled values)
               (agent-ticket-wait ticket :timeout 5)
             (declare (ignore values))
             (is (not (null settled))))
           (is (= 2 (length (served-requests adapter))))
           (is (contains "steered from the mailbox" (messages-json adapter 1))))
      (agent-runner-stop runner))))
