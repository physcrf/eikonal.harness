;;;; fold.lisp --- the durable Schedule fold
;;;;
;;;; Port of `applyScheduleChanges', `foldScheduleEvents', and `allocateScheduleId'
;;;; in `packages/schedule/schedule/src/domain.ts'.
;;;;
;;;; Differences from the original:
;;;;   Records and changes are plists
;;;;     A record is `(:id … :kind … …)' and a change is
;;;;     `(:operation :create|:delete|:dispatch …)'; the original's tagged objects
;;;;     carry the same facts.
;;;;   The fold value is a struct
;;;;     `FOLDED-SCHEDULES' holds the active records in creation order and every id
;;;;     ever used, which is what the allocator reads.

(in-package #:eikonal.harness.schedule.schedule)

(defstruct (folded-schedules (:constructor %make-folded-schedules
                               (&key (active '()) (seen-ids '()))))
  "Every active record, in creation order, and every id ever used."
  (active '())
  (seen-ids '()))

(defun make-folded-schedules ()
  "The empty fold: no active records and no used ids."
  (%make-folded-schedules))

(defun %copy-fold (fold)
  (%make-folded-schedules :active (copy-list (folded-schedules-active fold))
                          :seen-ids (copy-list (folded-schedules-seen-ids fold))))

(defun %record-id (record)
  (getf record :id))

(defun %dispatch-record (record change)
  "RECORD after CHANGE, or NIL when the rule has no further occurrence."
  (let ((accepted (member :accepted-at change))
        (every (equal (getf record :kind) :every)))
    (cond
      ((not every)
       (when accepted
         (error 'schedule-log-error
                :message "one-shot dispatch must not contain acceptedAt"))
       nil)
      ((not accepted)
       (error 'schedule-log-error
              :message "every dispatch must contain acceptedAt"))
      (t
       (let ((occurrence (resolve-every-occurrence
                          (list :scheduled-at (getf record :scheduled-at)
                                :every-seconds (getf record :every-seconds))
                          (parse-offset-instant (getf change :accepted-at)))))
         (let ((next (getf occurrence :next-scheduled-at)))
           (when next
             (let ((copy (copy-list record)))
               (setf (getf copy :scheduled-at) next)
               copy))))))))

(defun apply-schedule-changes (fold changes)
  "FOLD after every CHANGE, in log order.

A reused id, a delete or dispatch naming an inactive id, and a dispatch that
disagrees with its rule are all refusals, because a durable log that cannot be
replayed is corruption rather than a warning."
  (let ((fold (%copy-fold fold)))
    (dolist (change changes)
      (case (getf change :operation)
        (:create
         (let* ((record (getf change :schedule))
                (id (%record-id record)))
           (when (member id (folded-schedules-seen-ids fold) :test #'equal)
             (error 'schedule-log-error
                    :message (format nil "schedule id ~s was reused" id)))
           (setf (folded-schedules-seen-ids fold)
                 (append (folded-schedules-seen-ids fold) (list id)))
           (setf (folded-schedules-active fold)
                 (append (folded-schedules-active fold) (list record)))))
        (:delete
         (let ((id (getf change :id)))
           (unless (member id (folded-schedules-active fold)
                           :key #'%record-id :test #'equal)
             (error 'schedule-log-error
                    :message (format nil "schedule delete targets inactive id ~s" id)))
           (setf (folded-schedules-active fold)
                 (remove id (folded-schedules-active fold)
                         :key #'%record-id :test #'equal))))
        (:dispatch
         (let* ((id (getf change :id))
                (record (find id (folded-schedules-active fold)
                              :key #'%record-id :test #'equal)))
           (unless record
             (error 'schedule-log-error
                    :message (format nil "schedule dispatch targets inactive id ~s" id)))
           (let ((next (%dispatch-record record change)))
             (if next
                 (setf (folded-schedules-active fold)
                       (substitute next record (folded-schedules-active fold) :test #'eq))
                 (setf (folded-schedules-active fold)
                       (remove record (folded-schedules-active fold) :test #'eq))))))
        (t
         (error 'schedule-log-error
                :message (format nil "unknown decoded schedule change ~s"
                                 (getf change :operation))))))
    fold))

(defun fold-schedule-events (events &optional (inherited-event-count 0))
  "FOLD the `schedule/change' events after the inherited prefix.

EVENTS is the ordered session log as plists of `:type' and `:data'."
  (unless (and (integerp inherited-event-count)
               (not (minusp inherited-event-count))
               (<= inherited-event-count (length events)))
    (error 'schedule-log-error
           :message "schedule inheritedEventCount must be within the supplied event log"))
  (let ((changes (loop for event in (nthcdr inherited-event-count events)
                       when (equal (getf event :type) :schedule/change)
                         collect (getf event :data))))
    (apply-schedule-changes (%make-folded-schedules) changes)))

(defun allocate-schedule-id (fold)
  "A fresh `schedule-N' id no earlier session-local id has used."
  (let ((seen (folded-schedules-seen-ids fold))
        (sequence (1+ (length (folded-schedules-seen-ids fold)))))
    (loop for candidate = (format nil "schedule-~a" sequence)
          unless (member candidate seen :test #'equal)
            return candidate
          do (incf sequence))))
