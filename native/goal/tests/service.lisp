;;;; service.lisp --- the goal service's lifecycle and its mutations
;;;;
;;;; Port of the two `GoalService' describes in tests/goal.spec.ts: creation and
;;;; replay (eleven cases) and mutations (fourteen), in the same order.
;;;;
;;;; Differences from the original, recorded where each one bites:
;;;;
;;;;   Timers are not faked
;;;;     `vi.useFakeTimers' has no counterpart.  A case that asserted an absolute
;;;;     clock reading asserts the same property against the real clock instead,
;;;;     and the monotonicity case writes a future timestamp into the log by hand
;;;;     and shows the next mutation keeps it, which is exactly the clamp.
;;;;   The inbox stub is not ported
;;;;     `createInboxStub' belongs to `dsh-agent-loop-testkit'.  The goal service
;;;;     must never reach the inbox, so a case that needs a durable inbox record
;;;;     writes the record `INBOX-APPEND' would have written.
;;;;   The invariant companion is not ported
;;;;     See log.md: every package's `invariant.ts' and its spec are left out.  The
;;;;     corrupt-append case therefore asserts the honest downstream behaviour —
;;;;     the log accepts the write and the strict replay retains the failure —
;;;;     rather than the write-time refusal the companion gives the original.

(in-package #:eikonal.harness.native.goal/tests)

(in-suite goal-suite)

;;; ---------------------------------------------------------------------------
;;; Creation and replay
;;; ---------------------------------------------------------------------------

(test does-not-activate-without-the-required-projection-registry
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    ;; Loaded without waiting: the service never activates for want of its
    ;; mandatory projection registry, so there is nothing to re-signal.
    (mount-native-goal ctx :projections nil :await nil)
    (is (null (context-get ctx +goal-service-name+)))))

(test applies-the-configured-default-and-writes-one-durable-goal-change
  (multiple-value-bind (ctx agent session) (harness :config (list :default-max-goal-rounds 17))
    (let ((seen '()))
      (context-on ctx 'goal/changed
                  (lambda (payload)
                    (push (getf (getf payload :change) :operation) seen)
                    nil))
      (let ((goal (goal-service-create (goals-of ctx) agent
                                       (list :objective "  finish the feature  "))))
        (is (matches goal (list :objective "finish the feature"
                                :phase :active
                                :revision 1
                                :max-goal-rounds 17
                                :rounds-started 0
                                :activation :armed)))
        ;; The clock is real here, so creation and update are asserted equal
        ;; rather than pinned to a written-down millisecond.
        (is (eql (getf goal :created-at) (getf goal :updated-at)))
        (is (string= "goal-" (getf goal :id)
                     :end2 5))
        (is (equal '(:create) seen))
        (is (equal '(:goal/change)
                   (mapcar #'event-type (coerce (session-events session 0 nil :decode nil) 'list))))
        (let ((change (decode-goal-change (event-data (aref (session-events session 0 nil :decode nil) 0)))))
          (is (eq :create (getf change :operation)))
          (is (equal (getf goal :id) (getf (getf change :goal) :id))))
        (is (null (inbox-next-step (agent-inbox agent))))
        (is (zerop (length (session-derive-messages session))))
        (is (matches (fold-goal (session-events session 0 nil :decode nil))
                     (list :goal (list :id (getf goal :id)) :rounds-started 0)))))))

(test uses-256-rounds-by-default-and-validates-create-input-inside-create
  (multiple-value-bind (ctx agent) (harness)
    (is (equal "GOAL_INVALID_OBJECTIVE"
               (error-code-of (lambda ()
                                (goal-service-create (goals-of ctx) agent
                                                     (list :objective "   "))))))
    (is (equal "GOAL_INVALID_MAX_ROUNDS"
               (error-code-of (lambda ()
                                (goal-service-create (goals-of ctx) agent
                                                     (list :objective "x" :max-goal-rounds 0))))))
    (let ((fractional (signalled-condition
                       (lambda () (goal-service-create (goals-of ctx) agent
                                                       (list :objective "x" :max-goal-rounds 1.5))))))
      (is (typep fractional 'goal-error))
      (is (typep fractional 'eikonal.harness.native.llm:harness.error)))
    (is (typep (signalled-condition
                (lambda () (goal-service-create (goals-of ctx) agent
                                                (list :objective "x"
                                                      :max-goal-rounds (1+ +max-safe-integer+)))))
               'goal-error))
    (is (= 256 (getf (goal-service-create (goals-of ctx) agent (list :objective "x"))
                     :max-goal-rounds)))))

(test also-resolves-the-default-when-constructed-directly
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (let* ((session (session-create (mint "goal-direct-construction")))
           (agent (live-agent ctx session))
           ;; No adapter or config normalization: the native service resolves its
           ;; own deployment default in ACTIVATE.
           (goals (make-goal-service
                   :context ctx
                   :agents (agents-of ctx)
                   :projections (registry-of ctx)
                   :on (listener-capability ctx)
                   :emit (emitter-capability ctx)
                   :configuration nil)))
      (activate goals)
      (unwind-protect
           (is (matches (goal-service-create goals agent (list :objective "direct"))
                        (list :objective "direct" :max-goal-rounds 256)))
        (deactivate goals)))))

(test rejects-invalid-direct-configuration
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (is (equal "GOAL_INVALID_MAX_ROUNDS"
               (error-code-of (lambda ()
                                (mount-native-goal ctx :config (list :default-max-goal-rounds -1))))))))

(test restores-a-seeded-goal-and-rounds-with-activation-disarmed
  (multiple-value-bind (first-ctx first-agent first-session) (harness)
    (let ((created (goal-service-create (goals-of first-ctx) first-agent
                                        (list :objective "seed me" :max-goal-rounds 9))))
      (append-round first-session created 1)
      (append-round first-session created 2)
      (multiple-value-bind (ctx agent) (detached-agent-harness "seeded-goal"
                                                               (session-events first-session 0 nil :decode nil))
        (is (matches (goal-service-get (goals-of ctx) agent)
                     (list :id (getf created :id)
                           :rounds-started 2
                           :activation :disarmed)))))))

(test inherits-the-completed-turn-goal-prefix-through-fork
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (mount-native-goal ctx)
    (let* ((parent-session (session-store-create (store-of ctx) ctx (mint "goal-fork-parent")))
           (parent-agent (live-agent ctx parent-session))
           (goal (goal-service-create (goals-of ctx) parent-agent
                                      (list :objective "inherit through fork"
                                            :max-goal-rounds 5))))
      (append-round parent-session goal 1)
      (let* ((child-session (session-store-fork (store-of ctx) ctx parent-session))
             (child-agent (live-agent ctx child-session)))
        (is (matches (goal-service-get (goals-of ctx) child-agent)
                     (list :id (getf goal :id)
                           :objective (getf goal :objective)
                           :rounds-started 1
                           :activation :disarmed)))
        ;; 0.2.1-rc.2: an ordinary fork is an independent session, so the header
        ;; carries no parent; the inherited prefix is what links the two logs.
        (is (null (session-header-parent-session (session-header child-session))))
        (is (session-header-is-seeded-p (session-header child-session)))
        (is (eql (session-next-seq parent-session)
                 (session-inherited-event-count child-session)))))))

(test disarms-live-activation-on-every-session-start-edge
  (multiple-value-bind (ctx agent session) (harness)
    (let ((activations '()))
      (context-on ctx 'goal/activation-changed
                  (lambda (payload)
                    (let ((goal (getf payload :goal)))
                      (push (list :activation (getf goal :activation)
                                  :id (getf goal :id)
                                  :revision (getf goal :revision))
                            activations))
                    nil))
      (let ((goal (goal-service-create (goals-of ctx) agent
                                       (list :objective "stay stopped after resume"))))
        (is (eq :armed (getf goal :activation)))
        (agent-dispatch-serial (agent-events ctx agent) 'agent/created (list :source :resume))
        (is (eq :disarmed (getf (goal-service-get (goals-of ctx) agent) :activation)))
        (let ((resumed (goal-service-resume (goals-of ctx) agent goal)))
          (is (matches resumed (list :phase :active :activation :armed :revision 2)))
          (setf activations (nreverse activations))
          (is (equal '(:armed :disarmed :armed)
                     (mapcar (lambda (entry) (getf entry :activation)) activations)))
          (is (equal (list (getf goal :id) (getf goal :id) (getf goal :id))
                     (mapcar (lambda (entry) (getf entry :id)) activations)))
          (is (equal '(1 1 2) (mapcar (lambda (entry) (getf entry :revision)) activations)))
          (is (not (signals-p (lambda () (fold-goal (session-events session 0 nil :decode nil)))))))))))

(test lets-a-lifecycle-owner-disarm-without-writing-a-durable-revision
  (multiple-value-bind (ctx agent session) (harness)
    (let* ((goal (goal-service-create (goals-of ctx) agent
                                      (list :objective "survive driver reload")))
           (before (length (session-events session 0 nil :decode nil)))
           (disarmed (goal-service-disarm (goals-of ctx) agent)))
      (is (matches disarmed (list :id (getf goal :id)
                                  :revision (getf goal :revision)
                                  :phase :active
                                  :activation :disarmed)))
      (is (= before (length (session-events session 0 nil :decode nil))))
      (is (matches (goal-service-resume (goals-of ctx) agent goal)
                   (list :revision 2 :activation :armed))))))

(test removes-the-service-and-projection-with-the-providing-fiber
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (multiple-value-bind (first fiber) (mount-native-goal ctx)
      (let* ((session (session-create (mint "goal-hmr")))
             (agent (live-agent ctx session))
             (goal (goal-service-create first agent
                                        (list :objective "survive service reload"))))
        (fiber-dispose fiber)
        (is (null (context-get ctx +goal-service-name+)))
        (is (null (session-projection-registry-state-of (registry-of ctx) session
                                                        +goal-projection-key+)))
        (is (signalled-with "goal projection is not registered"
                            (lambda () (goal-service-get first agent))))
        (mount-native-goal ctx)
        (let ((second (goals-of ctx)))
          (is (not (eq second first)))
          (is (matches (goal-service-get second agent)
                       (list :id (getf goal :id) :activation :disarmed))))))))

(test requires-the-exact-live-registry-instance-for-reads-and-mutations
  (multiple-value-bind (ctx agent) (harness)
    (let ((impostor (make-instance 'test-agent
                                   :id (agent-id agent)
                                   :session (session-create (agent-id agent))
                                   :inbox (make-instance 'inbox)
                                   :ctx ctx)))
      (is (equal "GOAL_AGENT_NOT_LIVE"
                 (error-code-of (lambda () (goal-service-get (goals-of ctx) impostor)))))
      (is (equal "GOAL_AGENT_NOT_LIVE"
                 (error-code-of (lambda ()
                                  (goal-service-create (goals-of ctx) impostor
                                                       (list :objective "no")))))))))

;;; ---------------------------------------------------------------------------
;;; Mutations
;;; ---------------------------------------------------------------------------

(test adapts-remote-creation-and-reuses-business-methods
  (multiple-value-bind (ctx agent) (harness)
    (let* ((created (goal-service-remote-export-create (goals-of ctx) agent
                                                       (list :objective "remote lifecycle")))
           (ref (getf created :ref))
           (edited (goal-service-edit (goals-of ctx) agent ref
                                      (list :objective "edited remotely")))
           (paused (goal-service-pause (goals-of ctx) agent edited))
           (resumed (goal-service-resume (goals-of ctx) agent paused))
           (completed (goal-service-complete (goals-of ctx) agent resumed))
           (cleared (goal-service-clear (goals-of ctx) agent completed)))
      (is (matches edited (list :objective "edited remotely" :revision 2)))
      (is (matches paused (list :phase :paused :revision 3)))
      (is (matches resumed (list :phase :active :revision 4)))
      (is (matches completed (list :phase :complete :revision 5)))
      (is (equal (list :id (getf ref :id) :revision 6) cleared)))))

(test edits-with-compare-and-set-revisions-and-rejects-empty-edits
  (multiple-value-bind (ctx agent) (harness)
    (let ((created (goal-service-create (goals-of ctx) agent
                                        (list :objective "old" :max-goal-rounds 4))))
      (is (equal "GOAL_INVALID_EDIT"
                 (error-code-of (lambda () (goal-service-edit (goals-of ctx) agent created nil)))))
      (let ((objective (goal-service-edit (goals-of ctx) agent created
                                          (list :objective " new "))))
        (is (matches objective (list :objective "new" :max-goal-rounds 4
                                     :revision 2 :activation :armed)))
        (is (equal "GOAL_STALE_REVISION"
                   (error-code-of (lambda ()
                                    (goal-service-edit (goals-of ctx) agent created
                                                       (list :max-goal-rounds 8))))))
        (let ((cap (goal-service-edit (goals-of ctx) agent objective
                                      (list :max-goal-rounds 8))))
          (is (matches cap (list :objective "new" :max-goal-rounds 8 :revision 3)))
          (is (equal "GOAL_INVALID_OBJECTIVE"
                     (error-code-of (lambda ()
                                      (goal-service-edit (goals-of ctx) agent cap
                                                         (list :objective " ")))))))))))

(test supports-pause-resume-block-and-completion-transitions
  (multiple-value-bind (ctx agent) (harness)
    (let ((goal (goal-service-create (goals-of ctx) agent (list :objective "lifecycle"))))
      (setf goal (goal-service-pause (goals-of ctx) agent goal))
      (is (matches goal (list :phase :paused :activation :disarmed :revision 2)))
      (setf goal (goal-service-resume (goals-of ctx) agent goal))
      (is (matches goal (list :phase :active :activation :armed :revision 3)))
      (setf goal (goal-service-block (goals-of ctx) agent goal
                                     (list :code "needs-input"
                                           :message "A choice is required.")))
      (is (matches goal (list :phase :blocked
                              :blocked-reason (list :code "needs-input"
                                                    :message "A choice is required.")
                              :activation :disarmed)))
      (setf goal (goal-service-resume (goals-of ctx) agent goal))
      (setf goal (goal-service-pause (goals-of ctx) agent goal))
      (setf goal (goal-service-complete (goals-of ctx) agent goal))
      (is (matches goal (list :phase :complete :activation :disarmed)))
      (is (equal "GOAL_INVALID_TRANSITION"
                 (error-code-of (lambda () (goal-service-resume (goals-of ctx) agent goal))))))))

(test allows-completion-from-every-stopped-phase-and-replacement-only-after-completion
  (dolist (phase '(:paused :blocked))
    (multiple-value-bind (ctx agent) (harness)
      (let* ((goal (goal-service-create (goals-of ctx) agent
                                        (list :objective (string-downcase (string phase)))))
             (stopped (if (eq phase :paused)
                          (goal-service-pause (goals-of ctx) agent goal)
                          (goal-service-block (goals-of ctx) agent goal
                                              (list :code "test-blocker"
                                                    :message "Blocked for the test."))))
             (complete (goal-service-complete (goals-of ctx) agent stopped))
             (replacement (goal-service-create (goals-of ctx) agent
                                               (list :objective (format nil "after ~a" phase)))))
        (is (eq :complete (getf complete :phase)))
        (is (not (equal (getf replacement :id) (getf complete :id))))
        (is (= 1 (getf replacement :revision)))))))

(test rejects-replacement-and-invalid-phase-transitions-while-a-resumable-goal-exists
  (multiple-value-bind (ctx agent) (harness)
    (let ((goal (goal-service-create (goals-of ctx) agent (list :objective "still active"))))
      (is (equal "GOAL_ALREADY_EXISTS"
                 (error-code-of (lambda ()
                                  (goal-service-create (goals-of ctx) agent
                                                       (list :objective "replacement"))))))
      (is (equal "GOAL_INVALID_TRANSITION"
                 (error-code-of (lambda () (goal-service-resume (goals-of ctx) agent goal)))))
      (let ((paused (goal-service-pause (goals-of ctx) agent goal)))
        (is (equal "GOAL_INVALID_TRANSITION"
                   (error-code-of (lambda () (goal-service-pause (goals-of ctx) agent paused)))))
        (is (equal "GOAL_INVALID_TRANSITION"
                   (error-code-of (lambda ()
                                    (goal-service-block (goals-of ctx) agent paused
                                                        (list :code "test-blocker"
                                                              :message "Blocked for the test."))))))))))

(test records-canonical-blocker-reasons-and-enforces-the-round-cap-on-resume
  (multiple-value-bind (ctx agent session) (harness)
    (let ((goal (goal-service-create (goals-of ctx) agent
                                     (list :objective "bounded" :max-goal-rounds 2))))
      (dolist (reason (list nil
                            #()
                            (list :code 1 :message "invalid code")
                            (list :code "round-limit" :message 1)
                            (list :code "Not Canonical" :message "invalid code")
                            (list :code "round-limit" :message "   ")))
        (is (equal "GOAL_INVALID_BLOCK_REASON"
                   (error-code-of (lambda () (goal-service-block (goals-of ctx) agent
                                                                 goal reason))))))
      (append-round session goal 1)
      (is (= 1 (getf (goal-service-get (goals-of ctx) agent) :rounds-started)))
      (append-round session goal 2)
      (let ((blocked (goal-service-block (goals-of ctx) agent goal
                                         (list :code "round-limit"
                                               :message "  Goal round limit reached.  "))))
        (is (matches blocked (list :phase :blocked
                                   :blocked-reason (list :code "round-limit"
                                                         :message "Goal round limit reached.")
                                   :rounds-started 2
                                   :activation :disarmed)))
        (is (equal "GOAL_INVALID_TRANSITION"
                   (error-code-of (lambda () (goal-service-resume (goals-of ctx) agent blocked)))))
        (let* ((edited (goal-service-edit (goals-of ctx) agent blocked
                                          (list :max-goal-rounds 3))))
          (is (equal (list :code "round-limit" :message "Goal round limit reached.")
                     (getf edited :blocked-reason)))
          (let ((resumed (goal-service-resume (goals-of ctx) agent edited)))
            (is (matches resumed (list :phase :active :max-goal-rounds 3 :activation :armed)))
            (is (null (getf resumed :blocked-reason)))
            (append-round session resumed 3)
            (let ((blocked-again (goal-service-block (goals-of ctx) agent resumed
                                                     (list :code "round-limit"
                                                           :message "Goal round limit reached."))))
              (is (eq :complete (getf (goal-service-complete (goals-of ctx) agent
                                                             blocked-again)
                                      :phase))))))))))

(test clears-through-a-revisioned-tombstone-and-permits-a-fresh-goal
  (multiple-value-bind (ctx agent session) (harness)
    (let* ((goal (goal-service-create (goals-of ctx) agent (list :objective "temporary")))
           (tombstone (goal-service-clear (goals-of ctx) agent goal)))
      (is (equal (list :id (getf goal :id) :revision 2) tombstone))
      (is (null (goal-service-get (goals-of ctx) agent)))
      (is (equal (list :rounds-started 0 :last-ref tombstone)
                 (fold-goal (session-events session 0 nil :decode nil))))
      (is (equal "GOAL_NOT_FOUND"
                 (error-code-of (lambda () (goal-service-clear (goals-of ctx) agent goal)))))
      (is (not (equal (getf (goal-service-create (goals-of ctx) agent
                                                 (list :objective "fresh"))
                            :id)
                      (getf goal :id)))))))

(test keeps-per-goal-mutation-timestamps-monotonic
  ;; PROVENANCE: the original fakes a backward-moving clock and asserts the
  ;; mutation timestamps stay at the earlier peak.  There is no clock to fake
  ;; here, so the peak is written into the log by hand — an external edit dated
  ;; far in the future — and the next mutations must keep it, which is what
  ;; `%NEXT-MUTATION-TIME' clamps.
  (multiple-value-bind (ctx agent session) (harness)
    (let* ((goal (goal-service-create (goals-of ctx) agent (list :objective "monotonic time")))
           (future (+ (getf goal :updated-at) 1000000))
           (external (list :kind :goal/change
                           :version 1
                           :operation :edit
                           :goal (list :id (getf goal :id)
                                       :revision (1+ (getf goal :revision))
                                       :objective (getf goal :objective)
                                       :phase :active
                                       :max-goal-rounds (getf goal :max-goal-rounds))
                           :rounds-started (getf goal :rounds-started)
                           :created-at (getf goal :created-at)
                           :updated-at future)))
      (session-append session :goal/change external)
      (let* ((current (goal-service-get (goals-of ctx) agent))
             (paused (goal-service-pause (goals-of ctx) agent current)))
        (is (= future (getf paused :updated-at)))
        (goal-service-clear (goals-of ctx) agent paused)
        (let* ((changes (remove-if-not (lambda (event) (eq :goal/change (event-type event)))
                                       (coerce (session-events session 0 nil :decode nil) 'list)))
               (last (decode-goal-change (event-data (car (last changes))))))
          (is (eq :clear (getf last :operation)))
          (is (= future (getf last :cleared-at)))
          (is (not (signals-p (lambda () (fold-goal (session-events session 0 nil :decode nil)))))))))))

(test contains-goal-notification-failures-and-preserves-later-listeners
  (multiple-value-bind (ctx agent) (harness)
    (let ((*warnings* '())
          (seen '()))
      (capture-logger-warnings ctx)
      (context-on ctx 'goal/changed
                  (lambda (payload)
                    (declare (ignore payload))
                    (error "broken observer")))
      (context-on ctx 'goal/changed
                  (lambda (payload)
                    (push (getf (getf payload :change) :operation) seen)
                    nil))
      (is (eq :active (getf (goal-service-create (goals-of ctx) agent
                                                 (list :objective "notify"))
                           :phase)))
      (is (equal '(:create) seen))
      (is (warned-about-p "broken observer")))))

(test commits-consecutive-revisions-through-durable-goal-events
  (multiple-value-bind (ctx agent session) (harness)
    (let* ((goal (goal-service-create (goals-of ctx) agent
                                      (list :objective "deferred" :max-goal-rounds 5)))
           (edited (goal-service-edit (goals-of ctx) agent goal
                                      (list :objective "deferred edit")))
           (paused (goal-service-pause (goals-of ctx) agent edited)))
      (is (matches paused (list :revision 3 :phase :paused :activation :disarmed)))
      (is (equal '(:goal/change :goal/change :goal/change)
                 (mapcar #'event-type (coerce (session-events session 0 nil :decode nil) 'list))))
      (is (matches (goal-service-get (goals-of ctx) agent)
                   (list :revision 3 :phase :paused)))
      (is (matches (fold-goal (session-events session 0 nil :decode nil))
                   (list :goal (list :revision 3 :phase :paused)))))))

(test publishes-a-mutation-consistently-to-a-reentrant-session-observer
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (mount-native-goal ctx)
    (let* ((session (session-store-create (store-of ctx) ctx (mint "goal-reentrant-observer")))
           (agent (live-agent ctx session))
           (observed nil))
      (context-on ctx 'session/event
                  (lambda (subject event)
                    (when (and (eq subject session) (eq :goal/change (event-type event)))
                      (setf observed (goal-service-get (goals-of ctx) agent)))
                    nil))
      (let ((created (goal-service-create (goals-of ctx) agent
                                          (list :objective "publish once"))))
        (is (equal observed created))
        (is (equal (goal-service-get (goals-of ctx) agent) created))
        (is (matches (fold-goal (session-events session 0 nil :decode nil))
                     (list :goal (list :id (getf created :id) :revision 1))))))))

(test does-not-delegate-goal-persistence-to-agent-injection
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-native-goal ctx)
    (let* ((session (session-create (mint "goal-independent-injection")))
           (agent (live-agent ctx session)))
      ;; TEST-AGENT's INJECT throws, so a create that reached the agent would fail.
      (is (matches (goal-service-create (goals-of ctx) agent
                                        (list :objective "persist directly"))
                   (list :objective "persist directly" :revision 1)))
      (is (null (inbox-next-step (agent-inbox agent))))
      (is (equal '(:goal/change)
                 (mapcar #'event-type (coerce (session-events session 0 nil :decode nil) 'list)))))))

(test observes-an-external-goal-change-and-disarms-local-activation
  (multiple-value-bind (ctx agent session) (harness)
    (let ((created (goal-service-create (goals-of ctx) agent
                                        (list :objective "before external edit"
                                              :max-goal-rounds 4))))
      (is (eq :armed (getf created :activation)))
      (let ((change (list :kind :goal/change
                          :version 1
                          :operation :edit
                          :goal (list :id (getf created :id)
                                      :revision (1+ (getf created :revision))
                                      :objective "observe external append"
                                      :phase :active
                                      :max-goal-rounds 4)
                          :rounds-started (getf created :rounds-started)
                          :created-at (getf created :created-at)
                          :updated-at (getf created :updated-at))))
        (session-append session :goal/change change)
        (is (matches (goal-service-get (goals-of ctx) agent)
                     (list :id (getf (getf change :goal) :id)
                           :objective (getf (getf change :goal) :objective)
                           :activation :disarmed)))))))

(test rejects-a-corrupt-append-while-preserving-the-valid-prefix
  ;; PROVENANCE: upstream asserts the corrupt append throws, because its
  ;; `invariant' companion validates every write.  That companion is not ported
  ;; (log.md, "invariants"), so the write lands and the strict replay retains the
  ;; failure; the valid prefix the client sees is the same either way.
  (multiple-value-bind (ctx agent session) (harness)
    (is (null (goal-service-get (goals-of ctx) agent)))
    (let ((valid (list :kind :goal/change
                       :version 1
                       :operation :create
                       :goal (list :id "goal-valid-prefix"
                                   :revision 1
                                   :objective "valid prefix"
                                   :phase :active
                                   :max-goal-rounds 4)
                       :rounds-started 0
                       :created-at 12
                       :updated-at 12)))
      (session-append session :goal/change valid)
      (is (matches (goal-service-get (goals-of ctx) agent)
                   (list :id "goal-valid-prefix" :objective "valid prefix")))
      (session-append session :goal/change
                      (%with (%with valid :operation :edit) :extra t))
      (is (signalled-with "goal snapshot change must have exactly"
                          (lambda () (goal-service-get (goals-of ctx) agent))))
      (is (matches (tail-goal ctx session)
                   (list :goal (list :id "goal-valid-prefix"
                                     :objective "valid prefix")))))))
