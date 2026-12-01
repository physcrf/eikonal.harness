;;;; replay.lisp --- the strict replay fold's refusals
;;;;
;;;; Port of the `goal replay validation' describe in tests/goal.spec.ts, eleven
;;;; cases in the same order.  Each case builds durable `goal/change' payloads and
;;;; folds them, either through a real detached session or straight through
;;;; DECODE-GOAL-CHANGE.
;;;;
;;;; Difference from the original: the inbox stub is not ported, so the one case
;;;; that appends and removes through it writes the durable `agent/inbox/spliced'
;;;; record that an append produces.  A removal is not modelled — the fold ignores
;;;; the inbox entirely, which is the property under test.

(in-package #:eikonal.harness.native.goal/tests)

(in-suite goal-suite)

;;; ---------------------------------------------------------------------------
;;; Payload builders
;;; ---------------------------------------------------------------------------

(defun %merge (base overrides)
  "BASE with OVERRIDES applied, the original's top-level object spread.

An entry that is already present keeps its position; a new one is appended."
  (let ((copy (copy-list base)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf copy key) value))
    copy))

(defun snapshot-change (&optional overrides)
  "The base create snapshot every replay case starts from, then OVERRIDES."
  (%merge (list :kind :goal/change
                :version 1
                :operation :create
                :goal (list :id "goal-validation"
                            :revision 1
                            :objective "validate"
                            :phase :active
                            :max-goal-rounds 2)
                :rounds-started 0
                :created-at 10
                :updated-at 10)
          overrides))

(defun mutation (current operation phase &optional overrides)
  "CURRENT advanced by one OPERATION landing on PHASE, then OVERRIDES.

The goal keeps CURRENT's objective and cap and takes the next revision; a blocked
phase carries the canonical test blocker reason, as the original spells it."
  (let* ((goal (getf current :goal))
         (next (append (list :id (getf goal :id)
                             :revision (1+ (getf goal :revision))
                             :objective (getf goal :objective)
                             :phase phase)
                       (when (eq phase :blocked)
                         (list :blocked-reason (list :code "test-blocker"
                                                     :message "Blocked for replay validation.")))
                       (list :max-goal-rounds (getf goal :max-goal-rounds)))))
    (%merge (%merge current (list :operation operation
                                 :goal next
                                 :updated-at (1+ (getf current :updated-at))))
            overrides)))

(defun one-change (change)
  "A fresh session's log holding exactly CHANGE."
  (let ((session (session-create (mint "validation"))))
    (session-append session :goal/change change)
    (session-events session 0 nil :decode nil)))

(defun fold-pair (first second)
  "The fold of FIRST followed by SECOND."
  (let ((session (session-create (mint "validation-pair"))))
    (session-append session :goal/change first)
    (session-append session :goal/change second)
    (fold-goal (session-events session 0 nil :decode nil))))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test keeps-durable-goal-state-independent-from-inbox-changes
  (let* ((change (snapshot-change))
         (session (session-create (mint "inbox-independent-change"))))
    (session-append session :goal/change change)
    (is (matches (fold-goal (session-events session 0 nil :decode nil))
                 (list :goal (list :id (getf (getf change :goal) :id) :revision 1))))
    (append-injection session "unrelated pending context")
    (is (matches (fold-goal (session-events session 0 nil :decode nil))
                 (list :goal (list :id (getf (getf change :goal) :id) :revision 1))))))

(test ignores-unrelated-metadata-and-non-goal-round-sources
  (is (null (decode-goal-change nil)))
  (is (null (decode-goal-change (list :kind "other"))))
  (let ((session (session-create (mint "unrelated"))))
    (append-injection session "other")
    (is (equal (list :rounds-started 0) (fold-goal (session-events session 0 nil :decode nil))))
    (let ((turn (next-turn session)))
      (session-append session :turn/start (list :turn turn))
      (session-append session :user/message (plugin-message "ordinary") :surface-op :append)
      (session-append session :turn/end (list :turn turn :reason (list :kind :completed))))
    (is (equal (list :rounds-started 0) (fold-goal (session-events session 0 nil :decode nil))))))

(test rejects-rounds-attributed-to-another-goal
  (let ((session (session-create (mint "other-goal-round"))))
    (session-append session :goal/change (snapshot-change))
    (append-round session (list :id "goal-other" :revision 1) 1)
    (is (signalled-with "not the next admitted round"
                        (lambda () (fold-goal (session-events session 0 nil :decode nil)))))))

(test rejects-unsupported-versions-operations-and-extra-top-level-fields
  (is (signalled-with "unsupported goal change version"
                      (lambda () (decode-goal-change (%with (snapshot-change) :version 2)))))
  (is (signalled-with "operation is invalid"
                      (lambda () (decode-goal-change (%with (snapshot-change)
                                                            :operation :explode)))))
  (is (signalled-with "snapshot change must have exactly"
                      (lambda () (decode-goal-change (%with (snapshot-change) :extra t)))))
  (is (signalled-with "clear change must have exactly"
                      (lambda ()
                        (decode-goal-change
                         (list :kind :goal/change
                               :version 1
                               :operation :clear
                               :cleared (list :id "x" :revision 2)
                               :cleared-at 1
                               :extra t))))))

(test rejects-invalid-create-and-missing-current-mutation-sequences
  (let* ((base (snapshot-change))
         (goal (getf base :goal))
         (invalid (list (%with base :goal (%with goal :revision 2))
                        (%with base :goal (%with goal :phase :paused))
                        (%with base :rounds-started 1))))
    (dolist (change invalid)
      (is (signalled-with "goal create requires"
                          (lambda () (fold-goal (one-change change)))))))
  (let* ((base (snapshot-change))
         (edit (mutation base :edit :active)))
    (is (signalled-with "requires a current goal"
                        (lambda () (fold-goal (one-change edit)))))
    (is (signalled-with "clear requires a current goal"
                        (lambda ()
                          (fold-goal (one-change
                                      (list :kind :goal/change
                                            :version 1
                                            :operation :clear
                                            :cleared (list :id (getf (getf base :goal) :id)
                                                           :revision 2)
                                            :cleared-at 12))))))
    (let ((second (snapshot-change (list :goal (list :id "goal-second"
                                                     :revision 1
                                                     :objective "validate"
                                                     :phase :active
                                                     :max-goal-rounds 2)
                                         :created-at 20
                                         :updated-at 20))))
      (is (signalled-with "goal create requires"
                          (lambda () (fold-goal (fold-pair base second))))))))

(test rejects-stale-identity-counters-timestamps-and-definition-changes
  (let* ((base (snapshot-change))
         (goal (getf base :goal))
         (invalid (list (mutation base :edit :active
                                  (list :goal (list :id "goal-wrong"
                                                    :revision 2
                                                    :objective "validate"
                                                    :phase :active
                                                    :max-goal-rounds 2)))
                        (mutation base :edit :active (list :goal (%with goal :revision 3)))
                        (mutation base :edit :active (list :created-at 11))
                        (mutation base :edit :active (list :updated-at 9))
                        (mutation base :edit :active (list :rounds-started 1))
                        (mutation base :pause :paused
                                  (list :goal (list :id "goal-validation"
                                                    :revision 2
                                                    :objective "changed illegally"
                                                    :phase :paused
                                                    :max-goal-rounds 2)))
                        (mutation base :pause :paused
                                  (list :goal (list :id "goal-validation"
                                                    :revision 2
                                                    :objective "validate"
                                                    :phase :paused
                                                    :max-goal-rounds 3))))))
    (dolist (change invalid)
      (is (signals-p (lambda () (fold-goal (fold-pair base change))))))))

(test rejects-invalid-replayed-lifecycle-phase-transitions
  (let* ((base (snapshot-change))
         (invalid (list (mutation base :edit :paused)
                        (mutation base :pause :active)
                        (mutation base :resume :paused)
                        (mutation base :complete :active)
                        (mutation base :block :active))))
    (dolist (change invalid)
      (is (signals-p (lambda () (fold-goal (fold-pair base change)))))))
  (let* ((base (snapshot-change))
         (paused (mutation base :pause :paused))
         (exhausted (mutation paused :resume :active
                              (list :rounds-started 2
                                    :goal (list :id "goal-validation"
                                                :revision 3
                                                :objective "validate"
                                                :phase :active
                                                :max-goal-rounds 2))))
         (session (session-create (mint "exhausted-resume"))))
    (session-append session :goal/change base)
    (append-round session (getf base :goal) 1)
    (append-round session (getf base :goal) 2)
    (session-append session :goal/change (%with paused :rounds-started 2))
    (session-append session :goal/change exhausted)
    (is (signalled-with "exhausted round budget"
                        (lambda () (fold-goal (session-events session 0 nil :decode nil)))))))

(test rejects-invalid-clear-continuity-and-goal-id-reuse
  (let ((base (snapshot-change)))
    (is (signalled-with "advance the current goal"
                        (lambda ()
                          (fold-goal (fold-pair base
                                                (list :kind :goal/change
                                                      :version 1
                                                      :operation :clear
                                                      :cleared (list :id "goal-validation"
                                                                     :revision 3)
                                                      :cleared-at 11))))))
    (is (signalled-with "timestamp cannot precede"
                        (lambda ()
                          (fold-goal (fold-pair base
                                                (list :kind :goal/change
                                                      :version 1
                                                      :operation :clear
                                                      :cleared (list :id "goal-validation"
                                                                     :revision 2)
                                                      :cleared-at 9)))))))
  (let* ((base (snapshot-change))
         (goal (getf base :goal))
         (complete (mutation base :complete :complete))
         (same-current-id (snapshot-change (list :goal (copy-list goal)
                                                 :created-at 20
                                                 :updated-at 20)))
         (session (session-create (mint "reuse-complete"))))
    (session-append session :goal/change base)
    (session-append session :goal/change complete)
    (session-append session :goal/change same-current-id)
    (is (signalled-with "fresh active revision-one"
                        (lambda () (fold-goal (session-events session 0 nil :decode nil))))))
  (let* ((base (snapshot-change))
         (second (snapshot-change (list :goal (list :id "goal-second"
                                                    :revision 1
                                                    :objective "validate"
                                                    :phase :active
                                                    :max-goal-rounds 2)
                                        :created-at 20
                                        :updated-at 20)))
         (second-complete (mutation second :complete :complete))
         (same-current-id (snapshot-change (list :goal (copy-list (getf base :goal))
                                                 :created-at 30
                                                 :updated-at 30)))
         (session (session-create (mint "reuse-non-adjacent"))))
    (session-append session :goal/change base)
    (session-append session :goal/change (mutation base :complete :complete))
    (session-append session :goal/change second)
    (session-append session :goal/change second-complete)
    (session-append session :goal/change same-current-id)
    (is (signalled-with "fresh active revision-one"
                        (lambda () (fold-goal (session-events session 0 nil :decode nil))))))
  (let* ((base (snapshot-change))
         (clear (list :kind :goal/change
                      :version 1
                      :operation :clear
                      :cleared (list :id "goal-validation" :revision 2)
                      :cleared-at 11))
         (same-current-id (snapshot-change (list :goal (copy-list (getf base :goal))
                                                 :created-at 20
                                                 :updated-at 20)))
         (session (session-create (mint "reuse-clear"))))
    (session-append session :goal/change base)
    (session-append session :goal/change clear)
    (session-append session :goal/change same-current-id)
    (is (signalled-with "fresh active revision-one"
                        (lambda () (fold-goal (session-events session 0 nil :decode nil)))))))

(test rejects-non-positive-goal-round-sources
  (let ((session (session-create (mint "goal-source-without-meta"))))
    (let ((turn (next-turn session)))
      (session-append session :turn/start (list :turn turn))
      (session-append session :user/message
                      (goal-message "missing" "goal-missing-meta" 1 0)
                      :surface-op :append)
      (session-append session :turn/end (list :turn turn :reason (list :kind :completed))))
    (is (signalled-with "goal message source is invalid"
                        (lambda () (fold-goal (session-events session 0 nil :decode nil)))))))

(test rejects-malformed-snapshots-refs-counters-and-timestamps
  (let* ((base (snapshot-change))
         (goal (getf base :goal))
         (bad-goals (list 'null
                          (%with goal :extra t)
                          (%with goal :id "")
                          (%with goal :objective " ")
                          (%with goal :objective " padded ")
                          (%with goal :phase :unknown)
                          (%with goal :blocked-reason (list :code "unexpected"
                                                            :message "Only blocked goals have reasons."))
                          (%with goal :phase :blocked)
                          (%with (%with goal :phase :blocked) :blocked-reason nil)
                          (%with (%with goal :phase :blocked)
                                 :blocked-reason (list :code "test-blocker"
                                                       :message "Valid."
                                                       :extra t))
                          (%with (%with goal :phase :blocked)
                                 :blocked-reason (list :code "NOT_CANONICAL"
                                                       :message "Bad code."))
                          (%with (%with goal :phase :blocked)
                                 :blocked-reason (list :code "test-blocker"
                                                       :message " padded "))
                          (%with goal :revision 0)
                          (%with goal :max-goal-rounds -1))))
    (dolist (candidate bad-goals)
      (is (signals-p (lambda () (decode-goal-change (%with base :goal candidate)))))))
  (let ((base (snapshot-change)))
    (is (signalled-with "roundsStarted"
                        (lambda () (decode-goal-change (%with base :rounds-started -1)))))
    (is (signalled-with "createdAt"
                        (lambda () (decode-goal-change (%with base :created-at -1)))))
    (is (signalled-with "cannot precede"
                        (lambda () (decode-goal-change (%with base :updated-at 9)))))
    (is (signalled-with "tombstone"
                        (lambda ()
                          (decode-goal-change (list :kind :goal/change
                                                    :version 1
                                                    :operation :clear
                                                    :cleared 'null
                                                    :cleared-at 1)))))
    (is (signalled-with "non-empty"
                        (lambda ()
                          (decode-goal-change (list :kind :goal/change
                                                    :version 1
                                                    :operation :clear
                                                    :cleared (list :id "" :revision 1)
                                                    :cleared-at 1)))))
    (is (signalled-with "positive safe integer"
                        (lambda ()
                          (decode-goal-change (list :kind :goal/change
                                                    :version 1
                                                    :operation :clear
                                                    :cleared (list :id "x" :revision 0)
                                                    :cleared-at 1)))))))

(test folds-a-clear-tombstone-after-a-snapshot
  (let* ((change (snapshot-change))
         (session (session-create (mint "fold-clear"))))
    (session-append session :goal/change change)
    (session-append session :goal/change
                    (list :kind :goal/change
                          :version 1
                          :operation :clear
                          :cleared (list :id (getf (getf change :goal) :id) :revision 2)
                          :cleared-at 20))
    (is (equal (list :rounds-started 0
                     :last-ref (list :id (getf (getf change :goal) :id) :revision 2))
               (fold-goal (session-events session 0 nil :decode nil))))))
