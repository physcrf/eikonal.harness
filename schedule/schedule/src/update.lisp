;;;; update.lisp --- name, instruction, and timing updates of retained tasks
;;;;
;;;; Port of `packages/schedule/schedule/src/update.ts'.
;;;;
;;;; Differences from the original:
;;;;   Records are already decoded
;;;;     The original decodes the caller's `expected' wire record first; this port
;;;;     compares two decoded records with `DEEP-EQUAL-JSON', so an invalid expected
;;;;     record cannot even be constructed (`:invalid-rule' is therefore unreachable).
;;;;   Refusals are plists
;;;;     `(:id … :updated NIL :code :schedule-conflict)', `(:code :invalid-rule :message …)',
;;;;     as the original returns them; a caller converts them for the wire.
;;;;   Wall-clock rules need a fixed-offset zone
;;;;     `create daily/weekly/cron' resolve their first target with the same search the
;;;;     rules use, so an IANA zone is refused as schedule input.

(in-package #:eikonal.harness.schedule.schedule)

(defun schedule-prompt (prompt)
  "PROMPT trimmed and validated."
  (unless (and (stringp prompt)
               (plusp (length (string-trim '(#\Space #\Tab #\Newline #\Return) prompt))))
    (error 'schedule-input-error
           :code :invalid-prompt
           :message "prompt must be non-empty after trimming."))
  (string-trim '(#\Space #\Tab #\Newline #\Return) prompt))

(defun retained-title (record)
  "RECORD's stored title, validated at the durable boundary."
  (let ((title (getf record :title)))
    (unless (and (stringp title)
                 (plusp (length (string-trim '(#\Space #\Tab) title)))
                 (equal title (string-trim '(#\Space #\Tab) title)))
      (error 'schedule-log-error
             :message "title is required and must be non-empty after trimming."))
    title))

(defun %timing-selector (kind)
  (case kind
    (:at :at)
    (:every :every-seconds)
    (:daily :daily)
    (:weekly :weekly)
    (:cron :cron)
    (t nil)))

(defun validate-timing-change (change)
  "CHANGE validated as a timing change: `:kind' plus exactly its matching selector."
  (unless (consp change)
    (error 'schedule-input-error
           :code :invalid-rule
           :message "Timing change must be an object with exactly one supported timing selector."))
  (let ((selector (%timing-selector (getf change :kind))))
    (unless (and selector
                 (= 4 (length change))
                 (member (getf change :kind) '(:at :every :daily :weekly :cron) :test #'eq)
                 (not (null (member selector change :test #'eq))))
      (error 'schedule-input-error
             :code :invalid-rule
             :message "Timing change must contain exactly kind and its matching timing selector."))
    change))

(defun %normalized-time (time)
  "TIME as `HH:MM:SS.mmm', the stored spelling."
  (let* ((parts (uiop:split-string time :separator ":"))
         (seconds (third parts))
         (dot (position #\. seconds))
         (whole (if dot (subseq seconds 0 dot) seconds))
         (millis (if dot (parse-integer (concatenate 'string (subseq seconds (1+ dot)) "000")
                                        :end 3)
                     0)))
    (format nil "~2,'0d:~2,'0d:~2,'0d.~3,'0d"
            (parse-integer (first parts)) (parse-integer (second parts))
            (parse-integer whole) millis)))

(defun %normalize-weekdays (weekdays)
  "WEEKDAYS as unique ascending ISO weekdays."
  (unless (and (vectorp weekdays) (plusp (length weekdays)))
    (error 'schedule-input-error
           :code :invalid-rule
           :message "weekdays must be a non-empty array of ISO weekday numbers"))
  (let ((values (coerce weekdays 'list)))
    (dolist (value values)
      (unless (and (integerp value) (<= 1 value 7))
        (error 'schedule-input-error
               :code :invalid-rule
               :message "weekdays must be ISO weekday numbers between 1 and 7")))
    (coerce (sort (remove-duplicates values) #'<) 'vector)))

(defun create-every-schedule-record (id prompt every-seconds now title)
  "The durable fixed-rate record for a new or replaced rule."
  (let ((normalized (schedule-prompt prompt)))
    (unless (and (integerp every-seconds) (>= every-seconds +min-every-interval-seconds+))
      (error 'schedule-input-error
             :code :frequency-too-high
             :message (format nil "every_seconds must be at least ~a." +min-every-interval-seconds+)))
    (list :id id :kind :every :title (schedule-title title) :prompt normalized
          :every-seconds every-seconds
          :scheduled-at (future-instant (+ now (* every-seconds 1000)) now))))

(defun create-daily-schedule-record (id prompt daily now title)
  "The durable daily record for a new or replaced rule."
  (let* ((normalized (schedule-prompt prompt))
         (zone (getf daily :time-zone))
         (offset (%zone-offset zone))
         (time (%normalized-time (getf daily :time))))
    (multiple-value-bind (hour minute millis) (%parse-clock time)
      (declare (ignore millis))
      (let ((next (next-matching-target offset (constantly t) hour minute 0 now)))
        (unless next
          (error 'schedule-input-error
                 :code :time-out-of-range
                 :message "No future daily occurrence is representable as a four-digit-year UTC instant."))
        (list :id id :kind :daily :title (schedule-title title) :prompt normalized
              :time time :time-zone zone :scheduled-at (format-offset-instant next))))))

(defun create-weekly-schedule-record (id prompt weekly now title)
  "The durable weekly record for a new or replaced rule."
  (let* ((normalized (schedule-prompt prompt))
         (zone (getf weekly :time-zone))
         (offset (%zone-offset zone))
         (time (%normalized-time (getf weekly :time)))
         (weekdays (%normalize-weekdays (getf weekly :weekdays))))
    (multiple-value-bind (hour minute millis) (%parse-clock time)
      (declare (ignore millis))
      (let ((next (next-matching-target offset (%weekday-matcher (coerce weekdays 'list))
                                        hour minute 0 now)))
        (unless next
          (error 'schedule-input-error
                 :code :time-out-of-range
                 :message "No future weekly occurrence is representable as a four-digit-year UTC instant."))
        (list :id id :kind :weekly :title (schedule-title title) :prompt normalized
              :time time :time-zone zone :weekdays weekdays
              :scheduled-at (format-offset-instant next))))))

(defun create-cron-schedule-record (id prompt cron now title)
  "The durable cron record for a new or replaced rule."
  (let* ((normalized (schedule-prompt prompt))
         (zone (getf cron :time-zone))
         (offset (%zone-offset zone))
         (parsed (parse-cron-expression (getf cron :expression)))
         (next (next-cron-target parsed offset now)))
    (unless next
      (error 'schedule-input-error
             :code :time-out-of-range
             :message "No future cron occurrence is representable as a four-digit-year UTC instant."))
    (list :id id :kind :cron :title (schedule-title title) :prompt normalized
          :expression (getf parsed :canonical) :time-zone zone
          :scheduled-at (format-offset-instant next))))

(defun %with-content (record title prompt)
  "RECORD with TITLE and PROMPT, or RECORD itself when neither changed."
  (if (and (equal title (getf record :title))
           (equal prompt (getf record :prompt)))
      record
      (let ((copy (copy-list record)))
        (setf (getf copy :title) title)
        (setf (getf copy :prompt) prompt)
        copy)))

(defun changed-record (current title prompt change now)
  "CURRENT after CHANGE, or CURRENT when the normalized timing already matches."
  (when (null change)
    (return-from changed-record (%with-content current title prompt)))
  (validate-timing-change change)
  (let ((kind (getf current :kind)))
    (case (getf change :kind)
      (:at
       (let ((at (parse-at-input (getf change :at))))
         (if (and (member kind '(:after :at) :test #'eq)
                  (= at (parse-offset-instant (getf current :scheduled-at))))
             (%with-content current title prompt)
             (create-at-schedule-record (getf current :id) prompt (getf change :at) now title))))
      (:every
       (if (and (eq kind :every)
                (= (getf change :every-seconds) (getf current :every-seconds)))
           (%with-content current title prompt)
           (create-every-schedule-record (getf current :id) prompt
                                          (getf change :every-seconds) now title)))
      (:daily
       (if (and (eq kind :daily)
                (equal (%normalized-time (getf (getf change :daily) :time))
                       (getf current :time))
                (equal (getf (getf change :daily) :time-zone) (getf current :time-zone)))
           (%with-content current title prompt)
           (create-daily-schedule-record (getf current :id) prompt (getf change :daily) now title)))
      (:weekly
       (if (and (eq kind :weekly)
                (equal (%normalized-time (getf (getf change :weekly) :time))
                       (getf current :time))
                (equal (getf (getf change :weekly) :time-zone) (getf current :time-zone))
                (equalp (%normalize-weekdays (getf (getf change :weekly) :weekdays))
                        (getf current :weekdays)))
           (%with-content current title prompt)
           (create-weekly-schedule-record (getf current :id) prompt (getf change :weekly) now title)))
      (:cron
       (if (and (eq kind :cron)
                (equal (getf (parse-cron-expression (getf (getf change :cron) :expression))
                             :canonical)
                       (getf current :expression))
                (equal (getf (getf change :cron) :time-zone) (getf current :time-zone)))
           (%with-content current title prompt)
           (create-cron-schedule-record (getf current :id) prompt (getf change :cron) now title))))))

(defun resolve-schedule-update (current expected change now &optional (content nil))
  "CURRENT updated, or a refusal, after checking EXPECTED against it.

An omitted CHANGE, title, or prompt keeps the stored value; a supplied name or
instruction never re-anchors the schedule on its own; an equivalent normalized
timing change keeps the committed target."
  (unless (eikonal.harness.util.values:deep-equal-json current expected)
    (return-from resolve-schedule-update
      (list :id (getf current :id) :updated nil :code :schedule-conflict)))
  (handler-case
      (let* ((retained (retained-title current))
             (title (if (member :title content) (schedule-title (getf content :title)) retained))
             (prompt (if (member :prompt content) (schedule-prompt (getf content :prompt))
                         (getf current :prompt)))
             (record (changed-record current title prompt change now)))
        (list :id (getf current :id)
              :updated (not (eq record current))
              :record record))
    (schedule-input-error (condition)
      (list :code (schedule-input-error-code condition)
            :message (schedule-input-error-message condition)))
    (schedule-log-error (condition)
      (list :code :invalid-rule :message (schedule-log-error-message condition)))))
