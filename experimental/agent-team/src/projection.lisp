;;;; projection.lisp --- the team state folded from committed events
;;;;
;;;; Port of the fold in `packages/experimental/agent-team/src/projection.ts': the four
;;;; Team event types and the rules each states about phases, revisions, and message
;;;; identity.
;;;;
;;;; Differences from the original:
;;;;   State is a plist
;;;;     `(:id TEAM-ID :members (…) :tasks (…) :messages (…) :delivered (…) :next-task-number N
;;;;     [:failure TEXT])', the same fields the projection carries.
;;;;   A rejected event latches the failure
;;;;     The original catches the transition's error and stores its message in
;;;;     `failure', after which every later event is ignored: a projection that cannot
;;;;     trust its history must not pretend to.  This port does the same.

(in-package #:eikonal.harness.experimental.agent-team)

(defun empty-team-state (root-id)
  "The empty state of the Team ROOT-ID owns."
  (list :id root-id :members '() :tasks '()
        :messages '() :delivered '() :next-task-number 1))

(defparameter +team-event-types+
  '(:team/member :team/task :team/message/queued :team/message/delivered)
  "The event types the Team domain owns.")

(defun team-event-p (event)
  "Whether EVENT belongs to the Team domain."
  (member (getf event :type) +team-event-types+ :test #'eq))

(defun %replace-by-id (items item)
  "ITEMS with ITEM replacing the entry of the same `:id', or appended."
  (let ((copy (copy-list items)))
    (if (find (getf item :id) copy :key (lambda (candidate) (getf candidate :id))
              :test #'equal)
        (mapcar (lambda (candidate)
                  (if (equal (getf candidate :id) (getf item :id)) item candidate))
                copy)
        (append copy (list item)))))

(defun %numeric-task-id (id)
  "ID's `task-N' number, or NIL when it is not that shape."
  (when (and (stringp id) (> (length id) 5) (equal (subseq id 0 5) "task-"))
    (let ((number (subseq id 5)))
      (and (plusp (length number)) (every #'digit-char-p number)
           (parse-integer number)))))

(defun %apply-team-event (state event)
  "STATE after one Team EVENT, refusing the transitions the original refuses."
  (let ((type (getf event :type))
        (data (getf event :data)))
    (case type
      (:team/member
       (let* ((member (getf data :member))
              (name (getf member :name))
              (prior (find (getf member :id) (getf state :members)
                           :key (lambda (candidate) (getf candidate :id))
                           :test #'equal))
              (named (find name (getf state :members)
                           :key (lambda (candidate) (getf candidate :name))
                           :test #'equal)))
         (when (and named (not (equal (getf named :id) (getf member :id))))
           (error "teammate name ~s is reused by another member" name))
         (cond
           ((null prior)
            (unless (eq (getf member :phase) :provisioning)
              (error "teammate ~s must begin provisioning" name)))
           (t
            (unless (and (equal (getf prior :name) name)
                         (equal (getf prior :provider) (getf member :provider))
                         (equal (getf prior :context) (getf member :context)))
              (error "teammate ~s changed immutable identity fields" (getf member :id)))
            (when (or (not (eq (getf prior :phase) :provisioning))
                      (eq (getf member :phase) :provisioning))
              (error "teammate ~s has an invalid ~(~a~) -> ~(~a~) transition"
                     name (getf prior :phase) (getf member :phase)))))
         (let ((copy (copy-list state)))
           (setf (getf copy :members) (%replace-by-id (getf state :members) member))
           copy)))
      (:team/task
       (let* ((task (getf data :task))
              (prior (find (getf task :id) (getf state :tasks)
                           :key (lambda (candidate) (getf candidate :id))
                           :test #'equal)))
         (cond
           ((and (null prior) (/= (getf task :revision) 1))
            (error "team task ~s must begin at revision 1" (getf task :id)))
           ((and prior (/= (getf task :revision) (1+ (getf prior :revision))))
            (error "team task ~s revision is not contiguous" (getf task :id))))
         (assert-task-graph-candidate (getf state :tasks) task)
         ;; A numeric id moves the allocation counter past itself.
         (let ((next (getf state :next-task-number))
               (number (%numeric-task-id (getf task :id))))
           (when number
             (setf next (max next (1+ number))))
           (let ((copy (copy-list state)))
             (setf (getf copy :tasks) (%replace-by-id (getf state :tasks) task)
                   (getf copy :next-task-number) next)
             copy))))
      (:team/message/queued
       (let ((message (getf data :message)))
         (when (find (getf message :id) (getf state :messages)
                     :key (lambda (candidate) (getf candidate :id)) :test #'equal)
           (error "team message ~s was queued twice" (getf message :id)))
         (let ((copy (copy-list state)))
           (setf (getf copy :messages) (append (getf state :messages) (list message)))
           copy)))
      (:team/message/delivered
       (let* ((id (getf data :message-id))
              (queued (find id (getf state :messages)
                            :key (lambda (candidate) (getf candidate :id)) :test #'equal)))
         (unless queued
           (error "team message ~s was delivered before queueing" id))
         (unless (equal (getf queued :target-id) (getf data :target-id))
           (error "team message ~s target changed" id))
         (when (member id (getf state :delivered) :test #'equal)
           (error "team message ~s was delivered twice" id))
         (let ((copy (copy-list state)))
           (setf (getf copy :delivered) (append (getf state :delivered) (list id)))
           copy)))
      (t state))))

(defun apply-team-event (state event)
  "STATE after EVENT, or STATE with `:failure' set when the transition is invalid.

Once a failure is latched every later event is ignored: a projection that cannot trust
its history must not pretend to, and the client renders the failure instead."
  (when (getf state :failure)
    (return-from apply-team-event state))
  (unless (team-event-p event)
    (return-from apply-team-event state))
  (let ((team-id (getf (getf event :data) :team-id)))
    (when (and team-id (not (equal team-id (getf state :id))))
      (return-from apply-team-event state)))
  (handler-case (%apply-team-event state event)
    (error (condition)
      (let ((copy (copy-list state)))
        (setf (getf copy :failure) (princ-to-string condition))
        copy))))
