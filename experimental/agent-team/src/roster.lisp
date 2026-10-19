;;;; roster.lisp --- member resolution and message acceptance
;;;;
;;;; Port of `resolveActiveMember' and `MEMBER_NAME' in
;;;; `packages/experimental/agent-team/src/roster.ts', and of `messageAccepted' and its
;;;; inbox fold in `session-message.ts'.
;;;;
;;;; Differences from the original:
;;;;   State is a plist and events are plists
;;;;     `(:id ROOT-ID :members ((:id … :name … :phase …) …))' is the projection state; an
;;;;     event is `(:type :agent/inbox/spliced :data (:target :next-turn|:next-step
;;;;     :start N [:removed-count N] :inserted (MESSAGE …)))', as the Session log spells
;;;;     it.
;;;;   A refusal is a condition
;;;;     `TEAM-MEMBER-NOT-FOUND' is a condition carrying the name, which is the code the
;;;;     original puts in its `TeamError'.

(in-package #:eikonal.harness.experimental.agent-team)

(defparameter +member-name-pattern+ "^[a-z0-9]+(?:-[a-z0-9]+)*$"
  "A teammate's model-facing name: lower-case words joined by single hyphens.")

(defparameter +member-name-scanner+ (ppcre:create-scanner +member-name-pattern+)
  "The compiled member-name grammar.")

(define-condition team-member-not-found (error)
  ((name :initarg :name :reader team-member-not-found-name)
   (code :initform "TEAM_MEMBER_NOT_FOUND" :reader team-member-not-found-code))
  (:report (lambda (condition stream)
             (format stream "active teammate ~s not found"
                     (team-member-not-found-name condition)))))

(defun member-name-p (name)
  "Whether NAME is a teammate's accepted model-facing name."
  (and (stringp name) (ppcre:scan +member-name-scanner+ name)))

(defun resolve-active-member (state root-id raw-name)
  "The member RAW-NAME names, as `(:id … :name …)'.

`lead' resolves to the root even when no member row carries it; any other name must
match an **active** member, because a provisioning or retired teammate cannot receive
work."
  (let ((name (string-trim '(#\Space #\Tab #\Newline #\Return) raw-name)))
    (when (equal name "lead")
      (return-from resolve-active-member (list :id root-id :name name)))
    (let ((member (find name (getf state :members)
                        :key (lambda (candidate) (getf candidate :name))
                        :test #'equal)))
      (unless (and member (eq (getf member :phase) :active))
        (error 'team-member-not-found :name name))
      (list :id (getf member :id) :name name))))

;;; ---------------------------------------------------------------------------
;;; Message acceptance
;;; ---------------------------------------------------------------------------

(defun pending-inbox-messages (events)
  "The messages EVENTS leave awaiting a claim, in inbox order.

The fold replays every `agent/inbox/spliced' event over its target list, so a removal
is as visible as an insertion: a message that was spliced in and later spliced out is
not pending."
  (let ((inbox (list (cons :next-turn '()) (cons :next-step '()))))
    (dolist (event events)
      (when (eq (getf event :type) :agent/inbox/spliced)
        (let* ((data (getf event :data))
               (target (getf data :target))
               (entry (assoc target inbox :test #'eq)))
          (when entry
            (let ((pending (coerce (cdr entry) 'list))
                  (start (or (getf data :start) 0))
                  (removed (or (getf data :removed-count) 0))
                  (inserted (coerce (or (getf data :inserted) '()) 'list)))
              ;; SPLICE semantics: replace REMOVED messages at START with INSERTED.
              (setf (cdr entry)
                    (append (subseq pending 0 (min start (length pending)))
                            inserted
                            (nthcdr (min (+ start removed) (length pending)) pending))))))))
    (append (cdr (assoc :next-turn inbox :test #'eq))
            (cdr (assoc :next-step inbox :test #'eq)))))

(defun message-accepted-p (events predicate)
  "Whether a model-visible message or a pending inbox message matches PREDICATE.

A message is accepted the moment it joins history; before that it waits in the inbox,
and either place counts, because the caller asks whether the same message arrived rather
than whether it has been claimed."
  (or (some (lambda (event)
              (and (eq (getf event :type) :user/message)
                   (funcall predicate (getf event :data))))
            events)
      (some predicate (pending-inbox-messages events))))

;;; ---------------------------------------------------------------------------
;;; Interrupting and teardown grouping
;;; ---------------------------------------------------------------------------

(defun interrupt-decision (state root-id caller-role target-name live-status)
  "What interrupting TARGET-NAME does, given the caller's role and the target's liveness.

Answers `(:previous-status :running|:inactive)` — the status sampled **before** the
cancellation, which is what the caller reports — or signals.  Only the lead interrupts,
and it cannot interrupt itself: the lead's own turn is the one doing the interrupting."
  (unless (eq caller-role :lead)
    (error 'team-invalid-argument
           :code "TEAM_LEAD_REQUIRED"
           :message-text "only the Team Lead can interrupt teammates"))
  (let ((target (resolve-active-member state root-id target-name)))
    (when (equal (getf target :id) root-id)
      (error 'team-invalid-argument
             :code "TEAM_INVALID_TARGET"
             :message-text "the Team Lead cannot interrupt itself"))
    (list :target-id (getf target :id)
          :previous-status (if live-status live-status :inactive))))

(defun live-children-by-root (agents)
  "AGENTS grouped by the lead each roster child belongs to.

AGENTS is a list of `(:id … [:parent-id …] :roster-member-of ROOT-ID|NIL)' rows.  A row
counts only when it has a parent, that parent is itself in the list, and the row is a
roster member of it: a plain session child is not a teammate and must not be torn down
with the team.  Answers an alist of root id → child ids, in the order AGENTS supplies."
  (let ((groups '()))
    (dolist (agent agents)
      (let ((parent (getf agent :parent-id))
            (root-of (getf agent :roster-member-of)))
        (when (and parent
                   root-of
                   (equal root-of parent)
                   (find parent agents :key (lambda (candidate) (getf candidate :id))
                         :test #'equal))
          (let ((entry (assoc parent groups :test #'equal)))
            (if entry
                (setf (cdr entry) (append (cdr entry) (list (getf agent :id))))
                (setf groups (append groups
                                     (list (cons parent (list (getf agent :id)))))))))))
    groups))
