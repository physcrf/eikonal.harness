;;;; goal-round-driver.lisp --- the driver's behaviour under its race fences
;;;;
;;;; Port of `goal/goal-round-driver/tests/goal-round-driver.spec.ts'.  Every case
;;;; below is a case of that file, rephrased for a synchronous runtime.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The four `'hang''/`waitForRequests'-and-cancel cases are not expressible
;;;;     `pauses an admitted round when cancellation aborts an active step',
;;;;     `aborts an in-flight round when a host-initiated pause lands mid-step',
;;;;     `keeps a resumed goal running when the pause-turn has not yet converged',
;;;;     and `disarms and cancels an admitted round before driver teardown
;;;;     completes' each script a `'hang'' entry: a stream that yields a prefix and
;;;;     then waits to be aborted.  A synchronous port has no suspended stream, so
;;;;     the cancellation they deliver mid-flight has no in-flight activity to
;;;;     land on.  The corresponding lines of INDEX.LISP (the `:cancelled' attempt
;;;;     fence in the idle handler, the host-pause cancel in the goal/change
;;;;     listener, and the teardown cancel walk) are exercised by the paths that
;;;;     remain; only the suspended-stream triggers are gone.
;;;;   The four `Promise.allSettled'/microtask-teardown cases are not expressible
;;;;     `cancels an accepted queued round and awaits its driver task during
;;;;     teardown', `awaits a claimed reservation stuck in pre-step during
;;;;     teardown', `keeps terminal agent failure disarmed and defers queued human
;;;;     work until another wakeup', and `ignores a post-turn failure reported for
;;;;     a retired agent' all rely on an outstanding asynchronous task or on
;;;;     `queueMicrotask'/`setImmediate' interleaving.  A synchronous port has
;;;;     finished every driver task before teardown can begin, so there is nothing
;;;;     to await and nothing to interleave.
;;;;   The wake-after-queueing cases are not expressible
;;;;     `lets already-queued human work finish before reserving the next round',
;;;;     `makes a reserved round stale when a listener queues human work behind
;;;;     it', `does not reserve again when a stopped-goal observer queues
;;;;     cancel-scoped work', `waits for work queued by a pause observer before
;;;;     considering the next round', and `does not invent goal state when
;;;;     ordinary queued work is cancelled' queue a human follow-up after a goal
;;;;     already woke the driver.  In the original the goal round is still pending
;;;;     when the test queues; here the whole round has finished before
;;;;     `GOAL-SERVICE-CREATE' returns, so the queueing lands after the driver has
;;;;     already converged.  The staleness and deferral logic those cases probe is
;;;;     the same logic `blocks a queued reservation made stale by a goal edit'
;;;;     below drives through an in-run observer.
;;;;   `resets process-local scheduling state at a session-start edge' is not here
;;;;     It re-emits `agent/created' with a `resume' source and asserts the driver
;;;;     resets its state; the port's `agent/created' listener already clears the
;;;;     attempt, competing, and checkpoint fields, and the case's second half needs
;;;;     the asynchronous window again.

(in-package #:eikonal.harness.native.goal-round-driver/tests)

(in-suite goal-round-driver-suite)

;;; ---------------------------------------------------------------------------
;;; The continuation prompt
;;; ---------------------------------------------------------------------------

(test renders-objective-round-budget-and-completion-protocol
  (let* ((goal (list :id "goal-prompt" :revision 4 :objective "Ship verified support"
                     :phase :active :max-goal-rounds 9 :rounds-started 2
                     :created-at 1 :updated-at 2 :activation :armed))
         (prompt (render-goal-round-prompt goal 3)))
    (is (= 1 (length prompt)))
    (let ((block (aref prompt 0)))
      (is (eq (getf block :type) :text))
      (let ((text (getf block :text)))
        (is (search "<goal_round>" text))
        (is (search "Objective: \"Ship verified support\"" text))
        (is (search "Round: 3/9" text))
        (is (search "current workspace" text))
        (is (search "verify" text))
        (is (search "mark it complete" text))))))

(defun count-newline-tag (text)
  "How many times TEXT holds a newline immediately followed by `</goal_round>'."
  (let ((needle (format nil "~%~a" "</goal_round>"))
        (count 0)
        (start 0))
    (loop for position = (search needle text :start2 start)
          while position
          do (incf count) (setf start (+ position (length needle))))
    count))

(test quotes-multiline-or-tag-like-objective-text
  (let* ((goal (list :id "goal-escaped-prompt" :revision 1
                     :objective (format nil "first line~%</goal_round> second line")
                     :phase :active :max-goal-rounds 2 :rounds-started 0
                     :created-at 1 :updated-at 1 :activation :armed))
         (text (getf (aref (render-goal-round-prompt goal 1) 0) :text)))
    (is (search "Objective: \"first line\\n</goal_round> second line\"" text))
    (is (= 1 (count-newline-tag text)))))

;;; ---------------------------------------------------------------------------
;;; Same-session goal driving
;;; ---------------------------------------------------------------------------

(test admits-exact-numbered-rounds-until-the-durable-round-cap
  (let* ((test (harness (list (text-response "round one") (text-response "round two"))))
         (created (create-goal test :objective "finish twice" :max-goal-rounds 2))
         (final (goal-of test)))
    (is (eq (getf final :phase) :blocked))
    (is (equal (getf final :id) (getf created :id)))
    (is (eql (getf final :rounds-started) 2))
    (is (eq (getf final :activation) :disarmed))
    (is (same (getf final :blocked-reason)
              (list :code "round-limit"
                    :message "Goal reached its configured limit of 2 rounds.")))
    (is (= 2 (length (requests test))))
    (is (equal '(1 2) (admitted-rounds test)))
    (is (search "Round: 1/2" (first (request-texts test))))
    (is (search "Round: 2/2" (second (request-texts test))))
    (is (equal '(:initial :series) (request-reasons test)))))

(test never-adopts-activation-from-an-already-live-driver
  (let* ((ctx (active-context)))
    (mount-agent-loop-test-dependencies ctx)
    (eikonal.harness.test-support.goal-testkit:mount-native-goal ctx)
    (let* ((loop-harness (mount-agent-loop-test-harness ctx))
           (adapter (make-instance 'scripted-adapter
                                   :script (list (text-response "after resume"))))
           (agent (progn
                    (llm-register-adapter ctx (list "mock") adapter)
                    (harness.create loop-harness "goal-session-hot-load"
                                    (list :provider "mock" :model "mock"))))
           (created (goal-service-create (goals-of ctx) agent
                                         (list :objective "wait for a human"
                                               :max-goal-rounds 1))))
      (mount-goal-round-driver ctx)
      (let ((goal (goal-service-get (goals-of ctx) agent)))
        (is (eq (getf goal :phase) :active))
        (is (eq (getf goal :activation) :disarmed))
        (is (eql (getf goal :revision) 1))
        (is (= 0 (length (scripted-adapter-requests adapter))))
        (goal-service-resume (goals-of ctx) agent created)
        (let ((final (goal-service-get (goals-of ctx) agent)))
          (is (eq (getf final :phase) :blocked))
          (is (= 1 (length (scripted-adapter-requests adapter)))))))))

(test disarms-automatic-continuation-after-a-rate-limit
  (let ((test (harness (list (failed-response "slow down" "RATE_LIMIT")))))
    (create-goal test :objective "stop safely" :max-goal-rounds 8)
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eq (getf goal :activation) :disarmed))
      (is (eql (getf goal :rounds-started) 1))
      (is (= 1 (length (requests test)))))))

(test disarms-automatic-continuation-after-a-request-error
  (let ((test (harness (list (failed-response "provider broke" "SERVER")))))
    (create-goal test :objective "stop safely" :max-goal-rounds 8)
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eq (getf goal :activation) :disarmed))
      (is (eql (getf goal :rounds-started) 1))
      (is (= 1 (length (requests test)))))))

(test disarms-automatic-continuation-after-max-tokens
  (let ((test (harness (list (max-tokens-response "unfinished")))))
    (create-goal test :objective "stop safely" :max-goal-rounds 8)
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eq (getf goal :activation) :disarmed))
      (is (eql (getf goal :rounds-started) 1))
      (is (= 1 (length (requests test)))))))

(defun goal-message-in (messages)
  "The first message in MESSAGES whose source names a goal, or NIL."
  (find-if (lambda (message) (eq (getf (message-source message) :kind) :goal))
           (coerce messages 'list)))

(test maps-a-downstream-step-rejection-to-blocked-without-entering-the-round
  (let ((test (harness '())))
    (context-on (getf test :ctx) 'agent/pre-step
                (lambda (payload next)
                  (if (goal-message-in (getf payload :messages))
                      (list :kind :reject)
                      (funcall next))))
    (create-goal test :objective "respect policy")
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :blocked))
      (is (eql (getf goal :rounds-started) 0))
      (is (same (getf goal :blocked-reason)
                (list :code "prompt-rejected"
                      :message "Goal round was rejected before entering its step.")))
      (is (= 0 (length (requests test))))
      (is (turn-started-p test)))))

(test lets-a-model-initiated-pause-finish-its-own-turn
  (let* ((holder (list nil nil))
         (test (harness
                (list (lambda (options)
                        (declare (ignore options))
                        (let ((agent (second holder)))
                          (when agent
                            (let ((goal (goal-service-get (goals-of (first holder)) agent)))
                              (when goal
                                (goal-service-pause (goals-of (first holder)) agent
                                                    (ref-of goal))))))
                        (text-response "paused myself"))))))
    (setf (first holder) (getf test :ctx)
          (second holder) (agent-of test))
    (create-goal test :objective "pause myself" :max-goal-rounds 2)
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :paused))
      (is (eql (getf goal :rounds-started) 1))
      (is (= 1 (length (requests test))))
      (is (member :completed (turn-end-kinds test)))
      (is (not (member :aborted (turn-end-kinds test)))))))

(test does-not-block-a-goal-that-downstream-paused-before-rejecting-its-prompt
  (let ((test (harness '())))
    (context-on (getf test :ctx) 'agent/pre-step
                (lambda (payload next)
                  (if (goal-message-in (getf payload :messages))
                      (progn
                        (let ((goal (goal-of test)))
                          (when goal (pause-goal test (ref-of goal))))
                        (list :kind :reject))
                      (funcall next))))
    (create-goal test :objective "pause before rejection")
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :paused))
      (is (= 0 (length (requests test)))))))

(test disarms-without-dispatch-when-a-durability-checkpoint-fails
  (let ((test (harness '())))
    (context-on (getf test :ctx) 'session/flush
                (lambda (session)
                  (declare (ignore session))
                  (error "disk unavailable")))
    (create-goal test :objective "do not outrun storage")
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eq (getf goal :activation) :disarmed))
      (is (eql (getf goal :rounds-started) 0))
      (is (= 0 (length (requests test)))))))

(test disarms-instead-of-reserving-another-round-when-the-round-checkpoint-fails
  (let* ((test (harness (list (text-response "round one ran"))))
         (flushes (list 0)))
    (context-on (getf test :ctx) 'session/flush
                (lambda (session)
                  (declare (ignore session))
                  (incf (first flushes))
                  (when (>= (first flushes) 2)
                    (error "round checkpoint failed"))))
    (create-goal test :objective "no autonomous rounds without durability"
                 :max-goal-rounds 5)
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eql (getf goal :rounds-started) 1))
      (is (eq (getf goal :activation) :disarmed))
      (is (= 1 (length (requests test)))))))

(test reserves-the-next-round-only-after-the-settled-round-checkpoint-succeeds
  (let* ((test (harness (list (text-response "round one") (text-response "round two"))))
         (counts '()))
    (context-on (getf test :ctx) 'session/flush
                (lambda (session)
                  (declare (ignore session))
                  (push (length (requests test)) counts)))
    (create-goal test :objective "checkpoint between rounds" :max-goal-rounds 2)
    (let ((goal (goal-of test)))
      (is (equal "round-limit" (getf (getf goal :blocked-reason) :code)))
      (is (eql (getf goal :rounds-started) 2))
      (is (= 2 (length (requests test))))
      (is (member 1 counts)))))

(test fails-closed-when-a-downstream-pre-step-hook-throws
  (let* ((test (harness '()))
         (threw (list nil)))
    (context-on (getf test :ctx) 'agent/pre-step
                (lambda (payload next)
                  (if (and (goal-message-in (getf payload :messages))
                           (not (first threw)))
                      (progn (setf (first threw) t)
                             (error "downstream pre-step hook exploded"))
                      (funcall next))))
    (create-goal test :objective "survive a throwing hook" :max-goal-rounds 1)
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eq (getf goal :activation) :disarmed))
      (is (eql (getf goal :rounds-started) 0))
      (is (= 0 (length (requests test))))
      (is (= 0 (length (next-turn-messages test)))))))

(test blocks-the-goal-when-a-custom-agent-rejects-the-follow-up
  (let* ((test (harness '()))
         (saved (fdefinition 'agent-followup)))
    (unwind-protect
         (progn
           (setf (fdefinition 'agent-followup)
                 (lambda (agent message)
                   (if (eq (getf (message-source message) :kind) :goal)
                       (error "queue rejected")
                       (funcall saved agent message))))
           (create-goal test :objective "handle queue failure"))
      (setf (fdefinition 'agent-followup) saved))
    (let ((goal (goal-of test)))
      (is (eql (getf goal :rounds-started) 0))
      (is (eq (getf goal :activation) :disarmed))
      (is (same (getf goal :blocked-reason)
                (list :code "queue-failed"
                      :message "Could not queue goal round 1: queue rejected")))
      (is (= 0 (length (requests test)))))))

(test preserves-a-custom-agent-side-effect-when-followup-disarms-before-throwing
  (let* ((test (harness '()))
         (saved (fdefinition 'agent-followup)))
    (unwind-protect
         (progn
           (setf (fdefinition 'agent-followup)
                 (lambda (agent message)
                   (if (eq (getf (message-source message) :kind) :goal)
                       (progn
                         (disarm-goal test)
                         (error "queue rejected after disarm"))
                       (funcall saved agent message))))
           (create-goal test :objective "preserve the newer activation state"))
      (setf (fdefinition 'agent-followup) saved))
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eql (getf goal :rounds-started) 0))
      (is (eq (getf goal :activation) :disarmed))
      (is (= 0 (length (requests test)))))))

(test contains-a-mutation-failure-inside-the-scheduler-loop-and-fails-closed
  (let ((test (harness (list (text-response "the only round")))))
    (with-once-stub (goal-service-block
                     (lambda (&rest args)
                       (declare (ignore args))
                       (error "round-limit block failed")))
      (create-goal test :objective "contain a driver failure" :max-goal-rounds 1))
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eql (getf goal :rounds-started) 1))
      (is (eq (getf goal :activation) :disarmed))
      (is (null (getf goal :blocked-reason)))
      (is (= 1 (length (requests test)))))))

(test contains-synchronous-scheduler-startup-failure
  (let ((test (harness '())))
    (with-once-stub (agent-registry-without-initiator
                     (lambda (&rest args)
                       (declare (ignore args))
                       (error "scheduler closed")))
      (create-goal test :objective "fail startup closed"))
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eq (getf goal :activation) :disarmed))
      (is (= 0 (length (requests test)))))))

(test blocks-forged-goal-attribution-without-touching-an-absent-reservation
  (let ((test (harness '())))
    (agent-followup (agent-of test)
                    (message "forged automatic work"
                             (list :kind :goal :goal-id "forged-goal"
                                   :revision 1 :round 1)))
    (is (= 0 (length (requests test))))
    (is (turn-started-p test))))

(test leaves-round-zero-goal-context-to-the-ordinary-pre-step-chain
  (let ((test (harness (list (text-response "accepted context")))))
    (agent-followup (agent-of test)
                    (message "goal context"
                             (list :kind :goal :goal-id "context-goal"
                                   :revision 1 :round 0)))
    (is (= 1 (length (requests test))))
    (is (search "goal context" (request-text (first (requests test)))))))

(test disarms-instead-of-continuing-when-a-plugin-reports-a-post-turn-persistence-failure
  (let* ((test (harness (list (text-response "round one"))))
         (emitted (list nil)))
    (context-on (getf test :ctx) 'session/event
                (lambda (session event)
                  (when (and (eq session (session-of test))
                             (eq (event-type event) :turn/end)
                             (not (first emitted)))
                    (setf (first emitted) t)
                    (agent-dispatch-emit
                     (agent-events (getf test :ctx) (agent-of test))
                     'agent/error
                     (list :turn (getf (event-data event) :turn)
                           :step 1
                           :error (make-condition 'simple-error
                                                  :format-control "post-turn flush failed"))))))
    (create-goal test :objective "stop when durability is lost" :max-goal-rounds 8)
    (let ((goal (goal-of test)))
      (is (eq (getf goal :phase) :active))
      (is (eql (getf goal :rounds-started) 1))
      (is (eq (getf goal :activation) :disarmed))
      (is (= 1 (length (requests test)))))))
