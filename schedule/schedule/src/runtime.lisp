;;;; runtime.lisp --- the decisions one dispatch pass makes
;;;;
;;;; Port of the decision half of `packages/schedule/schedule/src/runtime.ts': which
;;;; tasks are due, which are delivered together, what each commit writes, and when
;;;; the next pass is due.
;;;;
;;;; Differences from the original:
;;;;   No timer and no Session I/O
;;;;     The class owns a `setTimeout' and resumes Sessions.  This port answers the
;;;;     decisions as functions, so a runtime is a small loop around them:
;;;;     `PLAN-DELIVERIES' is what one admitted group commits, and `NEXT-TIMER-DELAY'
;;;;     is the timer.
;;;;   Tasks are plists
;;;;     A task is `(:session-id … :record … :status :active|:inactive …)' as
;;;;     DELIVERY.LISP decodes it.

(in-package #:eikonal.harness.schedule.schedule)

(alexandria:define-constant +max-timer-delay-ms+ 2147483647
  :test #'equalp
  :documentation "The largest delay a platform timer represents without clamping.")

(defun task-due-p (task now)
  "Whether TASK is active and its committed target is at or before NOW."
  (and (eq (getf task :status) :active)
       (<= (parse-offset-instant (getf (getf task :record) :scheduled-at)) now)))

(defun due-tasks (tasks now)
  "The active tasks whose target has passed, in the supplied order."
  (remove-if-not (lambda (task) (task-due-p task now)) tasks))

(defun recurring-record-p (record)
  (member (getf record :kind) '(:every :daily :weekly :cron :rrule) :test #'eq))

(defun delivery-group (due task)
  "The tasks one pass delivers together, given DUE and the TASK that started it.

A recurring task is batched with every due recurring task of its own session, so one
message carries one session's due reminders; a one-shot is delivered alone."
  (if (recurring-record-p (getf task :record))
      (remove-if-not (lambda (candidate)
                       (and (equal (getf candidate :session-id) (getf task :session-id))
                            (recurring-record-p (getf candidate :record))))
                     due)
      (list task)))

(defun admitted-tasks (group now)
  "GROUP's members still due at NOW.

Session restoration can span a wall-clock rollback; a member whose target became
future again keeps its timer obligation rather than being delivered early."
  (remove-if-not (lambda (task)
                   (<= (parse-offset-instant (getf (getf task :record) :scheduled-at)) now))
                 group))

(defun plan-deliveries (group now message-id delivered-at &optional (retention (list :days 7 :records 100)))
  "The commits one admitted GROUP writes, given the acknowledgement MESSAGE-ID.

Each commitment is the whole next task: a one-shot becomes inactive; a recurring task
moves to its next occurrence, or becomes inactive when the rule is exhausted.  Both
append the delivery receipt with DELIVERED-AT."
  (let ((deliveries '()))
    (dolist (task group)
      (let* ((record (getf task :record))
             (recurring (recurring-record-p record)))
        (if (not recurring)
            ;; The status is replaced, not appended: a duplicate member would be
            ;; shadowed by the old one.
            (push (append (list :session-id (getf task :session-id)
                                :record record
                                :status :inactive)
                          (append-delivery task
                                           (list :scheduled-at (getf record :scheduled-at)
                                                 :delivered-at delivered-at
                                                 :message-id message-id)
                                           retention))
                  deliveries)
            (let* ((occurrence (resolve-recurring-occurrence record now))
                   (next (getf occurrence :next-scheduled-at))
                   (updated (copy-list record)))
              (setf (getf updated :scheduled-at) (or next (getf record :scheduled-at)))
              ;; The record is replaced, not appended: a second `:record' member
              ;; would be shadowed by the first one GETF finds.
              ;; The receipt names the occurrence that was delivered, which is the
              ;; committed target, not the new one.
              (let ((delivery (append-delivery task
                                               (list :scheduled-at (getf occurrence :occurrence-at)
                                                     :delivered-at delivered-at
                                                     :message-id message-id)
                                               retention)))
                (push (append (list :session-id (getf task :session-id)
                                    :record updated
                                    :status (if next :active :inactive))
                              delivery)
                      deliveries))))))
    (nreverse deliveries)))

(defun resolve-recurring-occurrence (record accepted-at)
  "The due occurrence and next target of a recurring RECORD."
  (case (getf record :kind)
    (:every (resolve-every-occurrence record accepted-at))
    (:daily (resolve-daily-occurrence record accepted-at))
    (:weekly (resolve-weekly-occurrence record accepted-at))
    (:cron (resolve-cron-occurrence record accepted-at))
    (:rrule (let* ((rule (parse-rrule (getf record :rrule)))
                   (occurrence (parse-offset-instant (getf record :scheduled-at))))
              (list :occurrence-at (getf record :scheduled-at)
                    :next-scheduled-at
                    (let ((next (rrule-next-occurrence rule occurrence)))
                      (when next (format-offset-instant next))))))
    (t (error 'schedule-log-error
              :message (format nil "~s is not a recurring rule" (getf record :kind))))))

(defun next-timer-delay (tasks failed-ids now)
  "How long until the next active target, or NIL when nothing is scheduled.

FAILED-IDS names tasks whose delivery failed this pass: their target stays due, but
they are not re-armed, so a refused admission does not spin the timer."
  (let ((next nil))
    (dolist (task tasks)
      (when (and (eq (getf task :status) :active)
                 (not (member (getf (getf task :record) :id) failed-ids :test #'equal)))
        (let ((target (parse-offset-instant (getf (getf task :record) :scheduled-at))))
          (setf next (if next (min next target) target)))))
    (when next
      (max 0 (min (- next now) +max-timer-delay-ms+)))))
