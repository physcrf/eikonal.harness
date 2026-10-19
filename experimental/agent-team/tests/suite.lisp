;;;; suite.lisp --- the team task view

(in-package #:eikonal.harness.experimental.agent-team/tests)

(def-suite agent-team-suite :description "The agent team's task view.")

(in-suite agent-team-suite)

(defun task (&key (id "t1") (status :pending) (owner nil) (blocked-by '())
                  (write-scopes '()) (subject "Do it") (revision 1))
  (list :id id :revision revision :subject subject :description "why"
        :status status :blocked-by blocked-by :write-scopes write-scopes
        :owner-id owner))

(defun state (&key (id "root") (members '()) (tasks '()))
  (list :id id :members members :tasks tasks))

(test write-scopes-overlap-on-components-only
  (is (scopes-overlap-p "src/a" "src/a"))
  (is (scopes-overlap-p "src/a" "src/a/b"))
  (is (scopes-overlap-p "src/a/b" "src/a"))
  ;; A shared prefix that is not a whole component does not overlap.
  (is (not (scopes-overlap-p "src/ab" "src/a")))
  (is (not (scopes-overlap-p "src/a" "src/b"))))

(test readiness-needs-every-blocker-completed
  (let* ((blocker (task :id "t0" :status :completed))
         (blocked (task :id "t1" :blocked-by (list "t0")))
         (team (state :tasks (list blocker blocked))))
    (is (task-ready-p team blocked))
    ;; An unfinished blocker keeps it unready.
    (let ((other (state :tasks (list (task :id "t0" :status :in_progress) blocked))))
      (is (not (task-ready-p other blocked))))
    ;; A blocker the state does not describe is not completed.
    (let ((missing (state :tasks (list blocked))))
      (is (not (task-ready-p missing blocked))))))

(test a-view-names-its-owner
  ;; An unowned task shows no owner name.
  (let ((view (project-task-view (state) (task))))
    (is (null (getf view :owner-name))))
  ;; The root's own work is the lead's.
  (let ((view (project-task-view (state :id "root") (task :owner "root"))))
    (is (equal "lead" (getf view :owner-name))))
  ;; A member is named from the roster.
  (let ((view (project-task-view (state :members (list (list :id "m1" :name "Ada")))
                                 (task :owner "m1"))))
    (is (equal "Ada" (getf view :owner-name)))))

(test a-view-is-ready-only-while-pending-and-unblocked
  (let ((team (state :tasks (list (task :id "t0" :status :completed)))))
    (let ((view (project-task-view team (task :blocked-by (list "t0")))))
      (is (getf view :ready)))
    ;; Running work is not offered again.
    (is (not (getf (project-task-view team (task :status :in_progress
                                                  :blocked-by (list "t0")))
                   :ready))))
  ;; The view copies its lists rather than sharing them.
  (let* ((original (task :blocked-by (list "t0") :write-scopes (list "src/a")))
         (view (project-task-view (state) original)))
    (is (equal '("t0") (getf view :blocked-by)))
    (is (not (eq (getf view :blocked-by) (getf original :blocked-by))))))

(test write-scope-warnings-name-the-other-task
  (let* ((running (task :id "t2" :status :in_progress :write-scopes (list "src/a")))
         (mine (task :id "t1" :write-scopes (list "src/a/b")))
         (view (project-task-view (state :tasks (list running mine)) mine)))
    (is (equal '("write scopes overlap with t2") (getf view :write-scope-warnings))))
  ;; A completed task's scope is not a warning: its work already landed.
  (let* ((done (task :id "t2" :status :completed :write-scopes (list "src/a")))
         (mine (task :id "t1" :write-scopes (list "src/a")))
         (view (project-task-view (state :tasks (list done mine)) mine)))
    (is (null (getf view :write-scope-warnings))))
  ;; Disjoint scopes warn about nothing.
  (let* ((running (task :id "t2" :status :in_progress :write-scopes (list "src/b")))
         (mine (task :id "t1" :write-scopes (list "src/a")))
         (view (project-task-view (state :tasks (list running mine)) mine)))
    (is (null (getf view :write-scope-warnings)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'agent-team-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness agent team Common Lisp port~%"
            passed)
    (unless passed
      (error "The agent team test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; Member resolution
;;;

(test member-names-are-lower-case-hyphenated-words
  (dolist (name '("ada" "ada-lovelace" "a1" "data-2"))
    (is (member-name-p name)))
  (dolist (name '("Ada" "-ada" "ada-" "ada--lovelace" "ada_lovelace" ""))
    (is (not (member-name-p name)))))

(test lead-resolves-to-the-root-without-a-member-row
  (is (equal (list :id "root" :name "lead")
             (resolve-active-member (list :id "root" :members '()) "root" "lead")))
  ;; Surrounding whitespace is trimmed before matching.
  (is (equal (list :id "root" :name "lead")
             (resolve-active-member (list :id "root") "root" "  lead "))))

(test only-active-members-receive-work
  (let ((state (list :id "root"
                     :members (list (list :id "m1" :name "ada" :phase :active)
                                    (list :id "m2" :name "bob" :phase :provisioning)))))
    (is (equal (list :id "m1" :name "ada") (resolve-active-member state "root" "ada")))
    ;; A provisioning member is not there yet.
    (let ((caught (handler-case (progn (resolve-active-member state "root" "bob") nil)
                    (team-member-not-found (condition) condition))))
      (is (equal "TEAM_MEMBER_NOT_FOUND" (team-member-not-found-code caught)))
      (is (equal "bob" (team-member-not-found-name caught))))
    ;; An unknown name is refused the same way.
    (let ((caught nil))
      (handler-case (resolve-active-member state "root" "nobody")
        (team-member-not-found () (setf caught t)))
      (is (not (null caught))))))

;;; ---------------------------------------------------------------------------
;;; Message acceptance
;;;

(defun splice (target start removed inserted)
  (list :type :agent/inbox/spliced
        :data (list :target target :start start :removed-count removed
                    :inserted (coerce inserted 'vector))))

(defun user-message (id)
  (list :type :user/message :data (list :id id)))

(test an-accepted-message-is-history-or-a-pending-splice
  (let ((predicate (lambda (message) (equal (getf message :id) "m1"))))
    ;; Joined history.
    (is (message-accepted-p (list (user-message "m1")) predicate))
    ;; Still pending in the inbox.
    (is (message-accepted-p (list (splice :next-turn 0 0 (list (list :id "m1")))) predicate))
    ;; A different message is not accepted.
    (is (not (message-accepted-p (list (user-message "m2")
                                       (splice :next-turn 0 0 (list (list :id "m3"))))
                                 predicate)))))

(test a-spliced-out-message-is-no-longer-pending
  (let ((predicate (lambda (message) (equal (getf message :id) "m1"))))
    ;; Inserted, then removed: not pending.
    (is (not (message-accepted-p (list (splice :next-turn 0 0 (list (list :id "m1")))
                                       (splice :next-turn 0 1 '()))
                                 predicate)))
    ;; Both targets are consulted, and the turns come before the steps.
    (is (message-accepted-p (list (splice :next-step 0 0 (list (list :id "m1"))))
                            predicate))))

;;; ---------------------------------------------------------------------------
;;; The task graph
;;;

(defun graph-task (id &key (status :pending) (blocked-by '()))
  (list :id id :status status :blocked-by blocked-by :revision 1 :subject "s"
        :description "d" :write-scopes '()))

(defun violation-of (thunk)
  (handler-case (progn (funcall thunk) nil)
    (team-task-graph-error (condition) (team-task-graph-error-violation condition))))

(test a-task-cannot-block-itself
  (is (eq :cycle (violation-of (lambda ()
                                 (assert-task-graph-candidate
                                  '() (graph-task "task-1" :blocked-by '("task-1"))))))))

(test a-blocker-must-exist-and-must-not-be-deleted
  (is (eq :missing (violation-of (lambda ()
                                   (assert-task-graph-candidate
                                    '() (graph-task "task-1" :blocked-by '("task-9")))))))
  (is (eq :missing (violation-of (lambda ()
                                   (assert-task-graph-candidate
                                    (list (graph-task "task-2" :status :deleted))
                                    (graph-task "task-1" :blocked-by '("task-2"))))))))

(test a-blocker-list-may-not-repeat-an-id
  (is (eq :duplicate (violation-of (lambda ()
                                     (assert-task-graph-candidate
                                      (list (graph-task "task-2"))
                                      (graph-task "task-1"
                                                  :blocked-by '("task-2" "task-2"))))))))

(test a-cycle-is-refused
  (let ((first (graph-task "task-1" :blocked-by '("task-2")))
        (second (graph-task "task-2" :blocked-by '("task-1"))))
    ;; Adding the second task closes the cycle.
    (is (eq :cycle (violation-of (lambda ()
                                   (assert-task-graph-candidate (list first) second))))))
  ;; A chain that is not a cycle is fine.
  (is (equal "task-3"
             (getf (assert-task-graph-candidate
                    (list (graph-task "task-1")
                          (graph-task "task-2" :blocked-by '("task-1")))
                    (graph-task "task-3" :blocked-by '("task-2")))
                   :id))))

(test a-deleted-task-is-outside-the-graph
  ;; A deleted task's own blockers are not validated, and nothing needs it.
  (is (equal "task-1"
             (getf (assert-task-graph-candidate
                    '() (graph-task "task-1" :status :deleted
                                    :blocked-by '("task-9")))
                   :id))))

;;; ---------------------------------------------------------------------------
;;; The projection fold
;;;

(defun member-event (state member)
  (list :type :team/member
        :data (list :team-id (getf state :id) :member member)))

(defun team-member (&key (id "m1") (name "ada") (phase :provisioning)
                    (provider "spawn") (context :fresh))
  (list :id id :name name :description "d" :provider provider
        :context context :phase phase))

(defun task-event (state task)
  (list :type :team/task :data (list :team-id (getf state :id) :task task)))

(defun queued-event (state message)
  (list :type :team/message/queued
        :data (list :team-id (getf state :id) :message message)))

(defun delivered-event (state id target)
  (list :type :team/message/delivered
        :data (list :team-id (getf state :id) :message-id id :target-id target)))

(test a-member-begins-provisioning-and-then-activates
  (let* ((state (empty-team-state "root"))
         (state (apply-team-event state (member-event state (team-member)))))
    (is (equal '("ada") (mapcar (lambda (m) (getf m :name)) (getf state :members))))
    ;; Provisioning -> active is the valid transition.
    (let ((state (apply-team-event state (member-event state (team-member :phase :active)))))
      (is (eq :active (getf (first (getf state :members)) :phase)))
      ;; And active -> provisioning is not.
      (let ((state (apply-team-event state (member-event state (team-member :phase :provisioning)))))
        (is (search "invalid" (getf state :failure)))))))

(test a-member-must-begin-provisioning-and-keep-its-identity
  ;; A new member that is already active is refused.
  (let ((state (apply-team-event (empty-team-state "root")
                                 (member-event (empty-team-state "root")
                                               (team-member :phase :active)))))
    (is (search "must begin provisioning" (getf state :failure))))
  ;; Changing the provider is a refusal.
  (let* ((state (apply-team-event (empty-team-state "root")
                                  (member-event (empty-team-state "root") (team-member))))
         (state (apply-team-event state (member-event state
                                                      (team-member :phase :active
                                                              :provider "other")))))
    (is (search "immutable identity" (getf state :failure))))
  ;; A name reused by another id is a refusal.
  (let* ((state (apply-team-event (empty-team-state "root")
                                  (member-event (empty-team-state "root") (team-member))))
         (state (apply-team-event state (member-event state (team-member :id "m2")))))
    (is (search "reused" (getf state :failure)))))

(test a-task-begins-at-revision-one-and-steps-by-one
  (let* ((state (empty-team-state "root"))
         (state (apply-team-event state (task-event state (graph-task "task-7")))))
    ;; The numeric id moved the allocation counter past it.
    (is (= 8 (getf state :next-task-number)))
    ;; Revision 2 continues it; revision 4 skips.
    (let ((second (graph-task "task-7")))
      (setf (getf second :revision) 2)
      (is (null (getf (apply-team-event state (task-event state second)) :failure))))
    (let ((skipped (graph-task "task-7")))
      (setf (getf skipped :revision) 4)
      (is (search "not contiguous"
                  (getf (apply-team-event state (task-event state skipped)) :failure)))))
  ;; A first event at revision 2 is refused.
  (let ((state (apply-team-event (empty-team-state "root")
                                 (task-event (empty-team-state "root")
                                             (let ((task (graph-task "task-1")))
                                               (setf (getf task :revision) 2)
                                               task)))))
    (is (search "begin at revision 1" (getf state :failure)))))

(test messages-are-queued-once-and-delivered-after-queueing
  (let* ((state (empty-team-state "root"))
         (message (list :id "msg-1" :target-id "m1" :text "hello"))
         (state (apply-team-event state (queued-event state message))))
    (is (= 1 (length (getf state :messages))))
    ;; Queueing the same id twice latches a failure.
    (is (search "queued twice"
                (getf (apply-team-event state (queued-event state message)) :failure)))
    ;; Delivery moves the id into the delivered list.
    (let ((state (apply-team-event state (delivered-event state "msg-1" "m1"))))
      (is (equal '("msg-1") (getf state :delivered)))
      ;; A second delivery is refused, and so is a different target.
      (is (search "delivered twice"
                  (getf (apply-team-event state (delivered-event state "msg-1" "m1"))
                        :failure))))
    (is (search "target changed"
                (getf (apply-team-event state (delivered-event state "msg-1" "m2"))
                      :failure)))))

(test an-unknown-event-or-another-teams-event-changes-nothing
  (let ((state (empty-team-state "root")))
    (is (eq state (apply-team-event state (list :type :user/message :data '()))))
    ;; A team-scoped event for another team is ignored without latching a failure.
    (let ((event (member-event (list :id "other") (team-member))))
      (is (eq state (apply-team-event state event))))))

(test a-latched-failure-ignores-every-later-event
  (let* ((state (apply-team-event (empty-team-state "root")
                                  (member-event (empty-team-state "root")
                                                (team-member :phase :active))))
         (failed (getf state :failure)))
    (is (not (null failed)))
    ;; A well-formed later event does not clear or change anything.
    (let ((state (apply-team-event state (member-event (empty-team-state "root") (team-member)))))
      (is (equal failed (getf state :failure)))
      (is (null (getf state :members))))))

;;; ---------------------------------------------------------------------------
;;; Input normalization
;;;

(test required-text-trims-and-bounds
  (is (equal "Build the thing" (required-text "  Build the thing  " "subject" 100)))
  ;; Empty is a refusal naming the field.
  (let ((caught (handler-case (progn (required-text "   " "subject" 100) nil)
                  (team-invalid-argument (condition) condition))))
    (is (search "subject must be non-empty" (team-invalid-argument-message caught))))
  ;; Over-long is a refusal naming the bound.
  (let ((caught (handler-case (progn (required-text (make-string 11 :initial-element #\a)
                                                    "subject" 10)
                                    nil)
                  (team-invalid-argument (condition) condition))))
    (is (search "exceeds 10 characters" (team-invalid-argument-message caught))))
  ;; A non-string reads as empty rather than crashing.
  (let ((caught nil))
    (handler-case (required-text nil "subject" 10)
      (team-invalid-argument () (setf caught t)))
    (is (not (null caught)))))

(test write-scopes-are-relative-and-normalized
  (is (equal "src/app" (write-scope "src/app")))
  (is (equal "src/app" (write-scope "./src/app")))
  (is (equal "src/app" (write-scope "src/app/")))
  (is (equal "src/app" (write-scope "src\\app")))
  ;; Absolute, drive-qualified, empty-segment, and dot-dot scopes are refused.
  (dolist (value '("/abs" "C:/win" "src//app" "src/./app" "../escape" "" "."))
    (let ((caught nil))
      (handler-case (write-scope value)
        (team-invalid-write-scope () (setf caught t)))
      (is (not (null caught)))))
  (let ((caught (handler-case (progn (write-scope "..") nil)
                  (team-invalid-write-scope (condition) condition))))
    (is (equal "TEAM_INVALID_WRITE_SCOPE" (team-invalid-write-scope-code caught)))
    (is (equal ".." (team-invalid-write-scope-value caught)))))

;;; ---------------------------------------------------------------------------
;;; Spawn admission
;;;

(defun spawn-request (&key (name "ada") (description "implement it")
                           (provider "spawn") (context :fresh) (prompt "go"))
  (list :name name :description description :provider provider
        :context context :prompt prompt))

(defun spawn-code (thunk)
  (handler-case (progn (funcall thunk) nil)
    (team-invalid-argument (condition) (team-invalid-argument-code condition))))

(test a-member-name-is-lower-kebab-and-never-lead
  (is (equal "ada-lovelace" (member-name "ada-lovelace")))
  (is (equal "TEAM_INVALID_MEMBER_NAME" (spawn-code (lambda () (member-name "Ada")))))
  (is (equal "TEAM_INVALID_MEMBER_NAME" (spawn-code (lambda () (member-name "lead")))))
  (is (equal "TEAM_INVALID_MEMBER_NAME"
             (spawn-code (lambda () (member-name (make-string 65 :initial-element #\a)))))))

(test a-spawn-request-states-its-context-and-required-texts
  (let ((member (validate-spawn-request (spawn-request :context :fork))))
    (is (equal "ada" (getf member :name)))
    (is (eq :fork (getf member :context)))
    (is (equal "go" (getf member :prompt))))
  (is (equal "TEAM_INVALID_ARGUMENT"
             (spawn-code (lambda () (validate-spawn-request (spawn-request :context :resume))))))
  ;; The required texts are trimmed and bounded.
  (is (equal "implement it"
             (getf (validate-spawn-request (spawn-request :description "  implement it "))
                   :description)))
  (is (spawn-code (lambda () (validate-spawn-request (spawn-request :provider "   "))))))

(test admission-refuses-a-used-name-and-a-full-team
  (let ((state (list :id "root"
                     :members (list (list :id "m1" :name "ada" :phase :active)))))
    (is (equal "TEAM_MEMBER_NAME_TAKEN"
               (spawn-code (lambda () (spawn-admission state (spawn-request) 10)))))
    ;; A fresh name is admitted while the team has room.
    (is (equal "bob"
               (getf (spawn-admission state (spawn-request :name "bob") 10) :name)))
    ;; At the limit even a fresh name is refused.
    (is (equal "TEAM_MEMBER_LIMIT"
               (spawn-code (lambda () (spawn-admission state (spawn-request :name "bob") 1)))))))

(test only-the-lead-creates-teammates-and-never-while-disposing
  (is (null (spawn-caller-refusal :lead nil)))
  (is (equal "TEAM_LEAD_REQUIRED" (spawn-code (lambda () (spawn-caller-refusal :teammate nil)))))
  (is (equal "TEAM_DISPOSED" (spawn-code (lambda () (spawn-caller-refusal :lead t))))))

;;; ---------------------------------------------------------------------------
;;; Interrupting and teardown grouping
;;;

(test only-the-lead-interrupts-and-never-itself
  (let ((state (list :id "root"
                     :members (list (list :id "m1" :name "ada" :phase :active)))))
    ;; A running teammate reports the status sampled before cancellation.
    (is (equal '(:target-id "m1" :previous-status :running)
               (interrupt-decision state "root" :lead "ada" :running)))
    ;; An absent live agent is reported inactive rather than as a failure.
    (is (equal :inactive
               (getf (interrupt-decision state "root" :lead "ada" nil) :previous-status)))
    ;; A teammate cannot interrupt anyone.
    (let ((caught nil))
      (handler-case (interrupt-decision state "root" :teammate "ada" :running)
        (team-invalid-argument (condition)
          (setf caught (team-invalid-argument-code condition))))
      (is (equal "TEAM_LEAD_REQUIRED" caught)))
    ;; The lead cannot interrupt itself.
    (let ((caught nil))
      (handler-case (interrupt-decision state "root" :lead "lead" :running)
        (team-invalid-argument (condition)
          (setf caught (team-invalid-argument-code condition))))
      (is (equal "TEAM_INVALID_TARGET" caught)))))

(test live-children-are-grouped-by-their-own-lead
  (let* ((agents (list (list :id "root")
                       (list :id "m1" :parent-id "root" :roster-member-of "root")
                       (list :id "m2" :parent-id "root" :roster-member-of "root")
                       ;; A plain session child of the lead is not a teammate.
                       (list :id "plain" :parent-id "root")
                       ;; A child whose recorded team is another root is not this lead's.
                       (list :id "m3" :parent-id "other" :roster-member-of "root")))
         (groups (live-children-by-root agents)))
    (is (equal 1 (length groups)))
    (is (equal "root" (car (first groups))))
    (is (equal '("m1" "m2") (cdr (first groups))))))
