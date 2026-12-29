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
  ;; running, one at a time and in order, leaving later calls in submission
  ;; order.  A threadless runner makes the partition observable without racing
  ;; the scheduler.
  (let* ((agent (stub-agent "runner-partition"))
         (runner (eikonal.harness.native.agent-loop::%make-agent-runner
                  agent "runner partition"))
         (call (eikonal.harness.native.agent-loop::make-agent-command
                :call :payload (lambda () :x)))
         (send (eikonal.harness.native.agent-loop::make-agent-command
                :send :payload (list :m :next-turn t)))
         (steer (eikonal.harness.native.agent-loop::make-agent-command
                 :steer :payload :m))
         (inject (eikonal.harness.native.agent-loop::make-agent-command
                  :inject :payload :m)))
    (setf (eikonal.harness.native.agent-loop::agent-runner-commands runner)
          (list call send steer inject))
    (is (eq send
            (eikonal.harness.native.agent-loop::%runner-take-input runner)))
    (is (eq steer
            (eikonal.harness.native.agent-loop::%runner-take-input runner)))
    (is (eq inject
            (eikonal.harness.native.agent-loop::%runner-take-input runner)))
    (is (null (eikonal.harness.native.agent-loop::%runner-take-input runner)))
    (is (equal (list call)
               (eikonal.harness.native.agent-loop::agent-runner-commands
                runner)))))

(test an-off-thread-steer-is-applied-through-the-mailbox
  ;; The public AGENT-STEER routes to the mailbox when the target has a runner
  ;; and the caller does not own it, so the running turn sees the steering at its
  ;; next step boundary.
  (let* ((ctx (plugin-ctx))
         (started (eikonal.harness.threads:make-semaphore :name "steer started"))
         (gate (eikonal.harness.threads:make-semaphore :name "steer gate"))
         (adapter
           (make-instance
            'mock-adapter
            :script
            (list (lambda (options)
                    (declare (ignore options))
                    (eikonal.harness.threads:signal-semaphore started)
                    (eikonal.harness.threads:wait-on-semaphore gate :timeout 5)
                    (text-response "done"))
                  (text-response "after steer"))))
         (agent (plugin-agent ctx "steer-through-mailbox" adapter))
         (runner (ensure-agent-runner agent)))
    (unwind-protect
         (let ((active (agent-runner-call
                        runner
                        (lambda () (agent-followup agent (user-text "start"))))))
           (is (eikonal.harness.threads:wait-on-semaphore started :timeout 5))
           (agent-steer agent (user-text "steered from another thread"))
           (eikonal.harness.threads:signal-semaphore gate)
           (multiple-value-bind (settled values)
               (agent-ticket-wait active :timeout 5)
             (declare (ignore values))
             (is (not (null settled))))
           (is (= 2 (length (served-requests adapter))))
           (is (contains "steered from another thread" (messages-json adapter 1))))
      (agent-runner-stop runner))))

(test an-off-thread-waking-send-to-an-idle-agent-waits-for-the-turn
  ;; A waking send to an idle runner agent keeps the synchronous contract: the
  ;; call returns after the turn it opened has closed, and the turn ran on the
  ;; agent's own thread.
  (let* ((ctx (plugin-ctx))
         (observed nil)
         (adapter
           (make-instance
            'mock-adapter
            :script
            (list (lambda (options)
                    (declare (ignore options))
                    (setf observed
                          (eikonal.harness.threads:current-thread))
                    (text-response "done")))))
         (agent (plugin-agent ctx "followup-waits" adapter))
         (runner (ensure-agent-runner agent)))
    (unwind-protect
         (progn
           (agent-followup agent (user-text "go"))
           (is (= 1 (length (served-requests adapter))))
           (is (eq :completed
                   (getf (car (last (turn-end-reasons (agent-session agent))))
                         :kind)))
           (is (eq (agent-runner-thread runner) observed))
           (is (agent-when-idle agent)))
      (agent-runner-stop runner))))

(test an-off-thread-maintenance-runs-on-the-agent-thread
  (let* ((ctx (plugin-ctx))
         (observed nil)
         (adapter (make-instance 'mock-adapter :script '()))
         (agent (plugin-agent ctx "runner-maintenance" adapter))
         (runner (ensure-agent-runner agent)))
    (unwind-protect
         (progn
           (agent-run-maintenance
            agent
            (lambda (signal)
              (declare (ignore signal))
              (setf observed
                    (eikonal.harness.threads:current-thread))))
           (is (eq (agent-runner-thread runner) observed)))
      (agent-runner-stop runner))))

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

(test run-turn-uses-an-existing-runner
  ;; HN1.5.2: a synchronous RUN-TURN on an agent that already has a runner is
  ;; submitted there, so the session log still has one writer.  The adapter runs
  ;; on the agent thread, not on the caller's.
  (let* ((ctx (plugin-ctx))
         (observed nil)
         (adapter
           (make-instance
            'mock-adapter
            :script
            (list (lambda (options)
                    (declare (ignore options))
                    (setf observed
                          (eikonal.harness.threads:current-thread))
                    (text-response "done")))))
         (agent (plugin-agent ctx "run-turn-runner" adapter))
         (runner (ensure-agent-runner agent)))
    (unwind-protect
         (multiple-value-bind (session end metrics)
             (eikonal.harness.boot.turn:run-turn agent "go")
           (is (not (null session)))
           (is (eq :completed (getf (getf end :reason) :kind)))
           (is (not (null metrics)))
           (is (eq (agent-runner-thread runner) observed)))
      (agent-runner-stop runner))))

(test run-turn-starts-a-runner-when-missing
  ;; HN1.5.3: the sync entry no longer leaves the turn on the caller's thread.
  ;; RUN-TURN starts the agent's runner when it has none and runs the turn there.
  (let* ((ctx (plugin-ctx))
         (observed nil)
         (adapter
           (make-instance
            'mock-adapter
            :script
            (list (lambda (options)
                    (declare (ignore options))
                    (setf observed
                          (eikonal.harness.threads:current-thread))
                    (text-response "done")))))
         (agent (plugin-agent ctx "run-turn-auto-runner" adapter)))
    (unwind-protect
         (multiple-value-bind (session end)
             (eikonal.harness.boot.turn:run-turn agent "go")
           (is (not (null session)))
           (is (eq :completed (getf (getf end :reason) :kind)))
           (let ((runner (find-agent-runner agent)))
             (is (not (null runner)))
             (is (eq (agent-runner-thread runner) observed))))
      (let ((runner (find-agent-runner agent)))
        (when runner (agent-runner-stop runner))))))

(test a-turn-wrapper-runs-on-the-agent-thread
  ;; A host handler bound around RUN-TURN no longer reaches a turn submitted to
  ;; the runner; TURN-WRAPPER travels with the turn and installs it there.  The
  ;; handler continues an exhausted budget, which only works on that thread.
  (let* ((ctx (plugin-ctx))
         (adapter
           (make-instance
            'mock-adapter
            :script
            (list (tool-call-response "c1" "flaky" +empty-object+)
                  (text-response "done"))))
         (agent (recovered-tool-agent ctx "turn-wrapper-thread" adapter 0))
         (runner (ensure-agent-runner agent)))
    (unwind-protect
         (multiple-value-bind (session end)
             (eikonal.harness.boot.turn:run-turn
              agent "go"
              :max-steps 1
              :turn-wrapper
              (lambda (thunk)
                (handler-bind
                    ((turn-budget-exhausted
                       (lambda (condition)
                         (declare (ignore condition))
                         (invoke-restart 'continue-turn :max-steps 2))))
                  (funcall thunk))))
           (is (eq :completed (getf (getf end :reason) :kind)))
           (is (= 2 (count :step/start (event-types session)))))
      (agent-runner-stop runner))))

(test cancelling-through-the-mailbox-drops-queued-commands
  ;; AGENT-CANCEL from another thread aborts the active turn at once and queues
  ;; the durable work; commands already in the mailbox are dropped and their
  ;; tickets rejected, so no later turn starts after the cancel.
  (let* ((ctx (plugin-ctx))
         (started (eikonal.harness.threads:make-semaphore :name "cancel started"))
         (gate (eikonal.harness.threads:make-semaphore :name "cancel gate"))
         (adapter
           (make-instance
            'mock-adapter
            :script
            (list (lambda (options)
                    (declare (ignore options))
                    (eikonal.harness.threads:signal-semaphore started)
                    (eikonal.harness.threads:wait-on-semaphore gate :timeout 5)
                    (text-response "done")))))
         (agent (plugin-agent ctx "runner-cancel" adapter))
         (runner (ensure-agent-runner agent)))
    (unwind-protect
         (let ((active
                 (agent-runner-call
                  runner
                  (lambda () (agent-followup agent (user-text "first")))))
               (queued nil))
           (is (eikonal.harness.threads:wait-on-semaphore started :timeout 5))
           (setf queued (agent-runner-call runner (lambda () :queued)))
           (agent-cancel agent (list :kind :user))
           ;; The queued command never runs; its waiter gets the rejection.
           (signals error (agent-ticket-wait queued))
           ;; Let the in-flight step finish; the aborted turn closes as :aborted.
           (eikonal.harness.threads:signal-semaphore gate)
           (multiple-value-bind (settled values)
               (agent-ticket-wait active :timeout 5)
             (declare (ignore values))
             (is (not (null settled))))
           (is (eq :aborted
                   (getf (car (last (turn-end-reasons (agent-session agent))))
                         :kind))))
      (agent-runner-stop runner))))
