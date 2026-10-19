;;;; wall.lisp --- the wall-clock rules
;;;;
;;;; Port of `resolveDailyOccurrence' and `resolveWeeklyOccurrence' in
;;;; `packages/schedule/schedule/src/domain.ts', with their date search.
;;;;
;;;; Differences from the original:
;;;;   Only fixed-offset zones resolve
;;;;     `Temporal.toZonedDateTime' reads the IANA database; this port resolves a
;;;;     rule in `UTC' or a fixed offset, and refuses an IANA name with the reason.
;;;;     A zone with daylight saving would need the database, which is the
;;;;     documented gap.
;;;;   The search is bounded
;;;;     The original walks back without a bound, relying on a committed target; this
;;;;     walk stops after 400 days (the Gregorian repetition window) and answers the
;;;;     committed target, which is the same value when the walk would succeed.

(in-package #:eikonal.harness.schedule.schedule)

(defparameter +wall-search-days+ 400
  "How many local dates a wall-clock search walks before giving up.")

(defun %zone-offset (time-zone)
  "TIME-ZONE's fixed offset in seconds, refusing an IANA name."
  (let ((offset (%parse-fixed-zone time-zone)))
    (unless offset
      (error 'schedule-input-error
             :code :invalid-time-zone
             :message (format nil "time_zone ~s needs the IANA database, which this port does not carry; use UTC or a fixed offset such as +08:00." time-zone)))
    offset))

(defun %local-fields (epoch-ms offset)
  "EPOCH-MS as (VALUES SECOND MINUTE HOUR DAY MONTH YEAR DAY-OF-WEEK) locally."
  (multiple-value-bind (second minute hour day month year day-of-week)
      (decode-universal-time (+ +unix-epoch+ (floor (+ epoch-ms (* offset 1000)) 1000)) 0)
    (values second minute hour day month year day-of-week)))

(defun %local-epoch (year month day hour minute second offset)
  "The epoch milliseconds of a local wall-clock time."
  (- (%epoch-ms year month day hour minute second 0) (* offset 1000)))

(defun %parse-clock (time)
  "TIME as HH:MM:SS with optional .fff, answering (VALUES HOUR MINUTE SECOND-MILLISECONDS)."
  (let* ((parts (uiop:split-string time :separator ":")))
    (unless (and (= 3 (length parts))
                 (every (lambda (part) (plusp (length part))) parts))
      (error 'schedule-log-error
             :message "time must be a local clock time HH:MM:SS with optional fractional seconds"))
    (let* ((seconds-part (third parts))
           (dot (position #\. seconds-part))
           (seconds (if dot (parse-integer (subseq seconds-part 0 dot))
                        (parse-integer seconds-part)))
           (fraction (if dot (parse-integer (subseq seconds-part (1+ dot))) 0)))
      (values (parse-integer (first parts))
              (parse-integer (second parts))
              (+ (* seconds 1000) fraction)))))

(defun %clock-matches-p (hour minute millis day-of-week matches-p)
  (declare (ignore hour minute))
  (funcall matches-p day-of-week))

(defun %decision (selector accepted-at)
  "ACCEPTED-AT validated as a decision instant."
  (unless (and (integerp accepted-at)
               (<= +min-four-digit-year-ms+ accepted-at)
               (<= accepted-at +max-four-digit-year-ms+))
    (error 'schedule-log-error
           :message (format nil "~a acceptedAt must be a representable four-digit-year instant" selector)))
  accepted-at)

(defun %local-day-fields (epoch-ms offset)
  "The local (VALUES DAY MONTH YEAR ISO-WEEKDAY) of EPOCH-MS."
  (multiple-value-bind (second minute hour day month year day-of-week)
      (decode-universal-time (+ +unix-epoch+ (floor (+ epoch-ms (* offset 1000)) 1000)) 0)
    (declare (ignore second minute hour))
    (values day month year (1+ day-of-week))))

(defun latest-due-occurrence (offset matches-p hour minute millis accepted-at saved-target)
  "The latest actual occurrence at or before ACCEPTED-AT, never before SAVED-TARGET.

MATCHES-P is called with the ISO weekday of each candidate local date."
  (let ((day-start (- accepted-at
                      (mod (+ accepted-at (* offset 1000)) (* 86400 1000)))))
    (block found
      (loop for step from 0 below +wall-search-days+
            do (multiple-value-bind (day month year weekday)
                   (%local-day-fields (- day-start (* step 86400 1000)) offset)
                 (when (funcall matches-p weekday)
                   (let ((candidate (%local-epoch year month day hour minute
                                                  (floor millis 1000) offset)))
                     (when (<= candidate accepted-at)
                       (return-from found (max candidate saved-target)))))))
      saved-target)))

(defun next-matching-target (offset matches-p hour minute millis now &optional after-epoch)
  "The first occurrence strictly after NOW, and on a later local date than AFTER-EPOCH."
  (let ((day-start (- now (mod (+ now (* offset 1000)) (* 86400 1000)))))
    (block found
      (loop for step from 0 below (* 7 +wall-search-days+)
            do (multiple-value-bind (day month year weekday)
                   (%local-day-fields (+ day-start (* step 86400 1000)) offset)
                 (when (funcall matches-p weekday)
                   (let ((candidate (%local-epoch year month day hour minute
                                                  (floor millis 1000) offset)))
                     (when (and (> candidate now)
                                (or (null after-epoch)
                                    (> (floor (+ candidate (* offset 1000)) 1000)
                                       (floor (+ after-epoch (* offset 1000)) 1000))))
                       (return-from found candidate))))))
      nil)))

(defun resolve-daily-occurrence (record accepted-at)
  "The latest due occurrence and the next future one of a daily rule.

RECORD is `(:time HH:MM:SS[.fff] :time-zone ZONE :scheduled-at INSTANT)'."
  (let* ((decision (%decision "daily" accepted-at))
         (saved-target (parse-offset-instant (getf record :scheduled-at)))
         (offset (%zone-offset (getf record :time-zone))))
    (when (< decision saved-target)
      (error 'schedule-log-error
             :message "daily dispatch cannot precede the active scheduledAt"))
    (multiple-value-bind (hour minute millis) (%parse-clock (getf record :time))
      (let ((occurrence (latest-due-occurrence offset (constantly t) hour minute millis
                                               decision saved-target)))
        (let ((next (next-matching-target offset (constantly t) hour minute millis
                                          decision occurrence)))
          (append (list :occurrence-at (format-offset-instant occurrence))
                  (when next (list :next-scheduled-at (format-offset-instant next)))))))))

(defun %weekday-matcher (weekdays)
  "A predicate over ISO weekdays."
  (lambda (day-of-week) (member day-of-week weekdays :test #'eql)))

(defun resolve-weekly-occurrence (record accepted-at)
  "The latest due occurrence and the next future one of a weekly rule.

RECORD adds `:weekdays', unique ascending ISO weekday numbers."
  (let* ((decision (%decision "weekly" accepted-at))
         (saved-target (parse-offset-instant (getf record :scheduled-at)))
         (offset (%zone-offset (getf record :time-zone)))
         (weekdays (getf record :weekdays)))
    (when (< decision saved-target)
      (error 'schedule-log-error
             :message "weekly dispatch cannot precede the active scheduledAt"))
    (multiple-value-bind (hour minute millis) (%parse-clock (getf record :time))
      (let ((occurrence (latest-due-occurrence offset (%weekday-matcher weekdays)
                                               hour minute millis decision saved-target)))
        (let ((next (next-matching-target offset (%weekday-matcher weekdays)
                                          hour minute millis decision occurrence)))
          (append (list :occurrence-at (format-offset-instant occurrence))
                  (when next (list :next-scheduled-at (format-offset-instant next)))))))))
