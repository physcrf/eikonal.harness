;;;; projection.lisp --- the `goal' projection unit
;;;;
;;;; Port of tests/projection.spec.ts.  Eight cases in one FiveAM suite, in the
;;;; same order.
;;;;
;;;; Difference from the original: the pure cases build their session events as
;;;; plists rather than through a store, because a fold reads only `type', `seq',
;;;; and `data'.  Nothing else about them changes.

(in-package #:eikonal.harness.native.goal/tests)

(in-suite goal-suite)

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test serves-null-before-the-first-create
  (multiple-value-bind (ctx agent session) (harness)
    (declare (ignore agent))
    (seed-message session)
    (is (eq 'null (tail-goal ctx session)))
    (is (eql (1- (session-next-seq session)) (tail-as-of-seq ctx session)))))

(test serves-the-whole-current-goal-after-create-and-tracks-mutations-last-wins
  (multiple-value-bind (ctx agent session) (harness)
    (seed-message session)
    (let ((created (goal-service-create (goals-of ctx) agent
                                        (list :objective "ship the goal bar"))))
      (is (matches (tail-goal ctx session)
                   (list :goal (list :id (getf created :id)
                                     :revision 1
                                     :objective "ship the goal bar"
                                     :phase :active)
                         :rounds-started 0)))
      (let* ((ref (list :id (getf created :id) :revision (getf created :revision)))
             (paused (goal-service-pause (goals-of ctx) agent ref)))
        (is (matches (tail-goal ctx session)
                     (list :goal (list :revision (getf paused :revision)
                                       :phase :paused))))
        (is (eql (1- (session-next-seq session)) (tail-as-of-seq ctx session)))))))

(test returns-to-null-after-a-clear-tombstone
  (multiple-value-bind (ctx agent session) (harness)
    (seed-message session)
    (let ((created (goal-service-create (goals-of ctx) agent
                                        (list :objective "temporary"))))
      (is (not (null (tail-goal ctx session))))
      (goal-service-clear (goals-of ctx) agent
                          (list :id (getf created :id)
                                :revision (getf created :revision)))
      (is (eq 'null (tail-goal ctx session))))))

(test does-not-let-inbox-changes-revive-a-cleared-goal
  (multiple-value-bind (ctx agent session) (harness)
    (let ((created (goal-service-create (goals-of ctx) agent
                                        (list :objective "stay cleared"))))
      (goal-service-clear (goals-of ctx) agent created)
      (append-injection session "unrelated pending context")
      (is (eq 'null (tail-goal ctx session)))
      (is (null (getf (fold-goal (session-events session 0 nil :decode nil)) :goal))))))

(test retains-strict-replay-failures-without-throwing-from-the-projection-drive
  (let* ((plain-user (message "hi"))
         (user (%event :user/message 0 plain-user))
         (current (list :goal (list :id "g1" :revision 1 :objective "x"
                                    :phase :active :max-goal-rounds 4)
                        :rounds-started 0 :created-at 1 :updated-at 1))
         (state (list :current current :seen-goal-ids (vector "g1") :failure 'null))
         (schema (projection-definition-state-schema +goal-projection-definition+))
         (empty (funcall (projection-definition-init +goal-projection-definition+)
                         nil nil)))
    (is (same state (funcall schema state)))
    (is (signals-p (lambda () (funcall schema (%with state :seen-goal-ids (vector))))))
    (is (signals-p (lambda () (funcall schema (%with state :current
                                                     (%with current :created-at 2
                                                                   :updated-at 1))))))
    (is (signals-p (lambda () (funcall schema (%with state :current
                                                     (%with current :rounds-started 5))))))
    (is (same empty (funcall schema empty)))
    (is (eq empty (apply-goal-projection empty user)))
    (is (same (%with state :current (%with current :rounds-started 1))
              (apply-goal-projection
               state (%event :user/message 1 (goal-message "continue" "g1" 1 1)))))
    (is (eq state (apply-goal-projection
                   state (%event :agent/inbox/spliced 1
                                 (list :target :next-step :start 0
                                       :inserted (vector plain-user))))))

    (let ((malformed (%event :goal/change 1
                             (list :kind :goal/change :version 1 :operation :create))))
      (is (search "goal snapshot change must have exactly"
                  (getf (apply-goal-projection state malformed) :failure)))
      (is (search "goal snapshot change must have exactly"
                  (getf (apply-goal-projection empty malformed) :failure))))

    (is (eq state (apply-goal-projection
                   state (%event :agent/inbox/spliced 3
                                 (list :target :next-step :start 0
                                       :inserted
                                       (vector (goal-message "later round"
                                                             "g1" 1 1)))))))
    ;; A non-message event (the registry drives EVERY committed event through
    ;; apply): early same-reference return.
    (is (eq state (apply-goal-projection state (%event :turn/start 3 (list :turn 1)))))
    ;; A declared goal/change record with a foreign payload kind is an owned-stream
    ;; failure.
    (let ((foreign (%event :goal/change 4 (list :kind "not-a-goal-change"))))
      (is (search "invalid kind" (getf (apply-goal-projection state foreign) :failure)))
      (let ((failed (%with state :failure "stop replay")))
        (is (eq failed (apply-goal-projection failed foreign)))))
    (is (search "current goal fold lacks timestamps"
                (getf (apply-goal-projection
                       (%with state :current (list :goal (getf current :goal)
                                                   :rounds-started 0))
                       (%event :user/message 1 (goal-message "continue" "g1" 1 1)))
                      :failure)))))

(test fails-host-goal-access-when-the-projection-retained-a-replay-failure
  (multiple-value-bind (ctx agent session) (harness)
    (goal-service-create (goals-of ctx) agent (list :objective "poisoned replay"))
    (let ((failure "goal replay failed at session event 0: invalid restored goal stream")
          (state (goal-unit-state ctx session)))
      (is (consp state))
      (setf (getf state :failure) failure)
      (is (null (agent-dispatch-serial (agent-events ctx agent) 'agent/created
                                       (list :source :resume))))
      (is (signalled-with failure (lambda () (goal-service-get (goals-of ctx) agent))))
      (is (matches (tail-goal ctx session)
                   (list :goal (list :objective "poisoned replay")))))))

(test has-no-goal-key-when-the-goal-service-is-not-composed
  (multiple-value-bind (ctx agent session) (harness :with-goal nil)
    (declare (ignore agent))
    (seed-message session)
    (is (not (goal-key-present-p ctx session)))))

(test drops-the-key-when-the-goal-fiber-unloads
  (multiple-value-bind (ctx agent session) (harness :with-goal nil)
    (declare (ignore agent))
    (seed-message session)
    (let ((fiber (nth-value 1 (mount-native-goal ctx))))
      (is (eq 'null (tail-goal ctx session)))
      (fiber-dispose fiber)
      (is (not (goal-key-present-p ctx session))))))
