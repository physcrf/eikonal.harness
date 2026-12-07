;;;; instant.lisp --- strict instant and local-calendar vocabulary
;;;;
;;;; Port of `instant.ts'.  Every entry that reads untrusted text answers a
;;;; discrimination result rather than signalling: the library carries no failure
;;;; vocabulary, and each caller maps a reason onto its own domain code.
;;;;
;;;; Calendar arithmetic is the port's own: a proleptic Gregorian date is converted
;;;; with the standard day-number algorithm rather than through ENCODE-UNIVERSAL-TIME,
;;;; which cannot represent year 1 without a timezone rule and refuses dates before
;;;; 1900 on some implementations.

(in-package #:eikonal.harness.util.time)

;;; ---------------------------------------------------------------------------
;;; Results
;;; ---------------------------------------------------------------------------

(defun instant-result-p (result)
  "Whether RESULT is a discrimination result this module answers."
  (and (listp result) (member (getf result :kind) '(:accepted :rejected) :test #'eq)))

(defun accepted-epoch (result)
  "RESULT's epoch milliseconds, which only an accepted result carries."
  (unless (eq :accepted (getf result :kind))
    (error "Not an accepted instant result: ~s" result))
  (getf result :epoch))

(defun rejected-reason (result)
  "RESULT's stable rejection reason, which only a rejected result carries."
  (unless (eq :rejected (getf result :kind))
    (error "Not a rejected instant result: ~s" result))
  (getf result :reason))

(defun %rejected (reason)
  (list :kind :rejected :reason reason))

(defun %accepted (epoch)
  (list :kind :accepted :epoch epoch))

;;; ---------------------------------------------------------------------------
;;; Epochs and calendar arithmetic
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +min-four-digit-year-ms+ -62135596800000
  :test #'equalp
  :documentation "`0001-01-01T00:00:00.000Z' in epoch milliseconds.")

(alexandria:define-constant +max-four-digit-year-ms+ 253402300799999
  :test #'equalp
  :documentation "`9999-12-31T23:59:59.999Z' in epoch milliseconds.")

(alexandria:define-constant +ms-per-day+ 86400000
  :test #'equalp)

(defun %days-from-civil (year month day)
  "Days between 1970-01-01 and YEAR-MONTH-DAY in the proleptic Gregorian calendar.

Howard Hinnant's `days_from_civil': the era contains 400 years and the year is
shifted so March is the first month, which is what makes the leap rule one
comparison."
  (let* ((adjusted (if (<= month 2) (1- year) year))
         (era (floor adjusted 400))
         (year-of-era (- adjusted (* era 400)))
         (shifted-month (if (> month 2) (- month 3) (+ month 9)))
         (day-of-year (+ (floor (+ (* 153 shifted-month) 2) 5) (1- day)))
         (day-of-era (+ (* year-of-era 365) (floor year-of-era 4)
                        (- (floor year-of-era 100)) day-of-year)))
    (- (+ (* era 146097) day-of-era) 719468)))

(defun %civil-from-days (days)
  "YEAR, MONTH, and DAY of DAYS after 1970-01-01, as three values."
  (let* ((z (+ days 719468))
         (era (floor z 146097))
         (day-of-era (- z (* era 146097)))
         (year-of-era (floor (- day-of-era (floor day-of-era 1460)
                                (- (floor day-of-era 36524))
                                (floor day-of-era 146096))
                             365))
         (year (+ year-of-era (* era 400)))
         (day-of-year (- day-of-era (+ (* 365 year-of-era) (floor year-of-era 4)
                                       (- (floor year-of-era 100)))))
         (shifted-month (floor (+ (* 5 day-of-year) 2) 153))
         (day (1+ (- day-of-year (floor (+ (* 153 shifted-month) 2) 5))))
         (month (if (< shifted-month 10) (+ shifted-month 3) (- shifted-month 9))))
    (values (if (<= month 2) (1+ year) year) month day)))

(defun %month-length (year month)
  "The number of days in YEAR-MONTH."
  (let ((leap (and (zerop (mod year 4))
                   (or (not (zerop (mod year 100))) (zerop (mod year 400))))))
    (case month
      ((1 3 5 7 8 10 12) 31)
      ((4 6 9 11) 30)
      (2 (if leap 29 28))
      (t 0))))

(defun %calendar-date-p (year month day)
  "Whether YEAR-MONTH-DAY is a date the Gregorian calendar has."
  (and (>= month 1) (<= month 12)
       (>= day 1) (<= day (%month-length year month))))

(defstruct (local-calendar-time (:constructor make-local-calendar-time
                                       (&key year month day hour minute second millisecond)))
  "Exact calendar fields of one local wall-clock value."
  (year 0) (month 0) (day 0) (hour 0) (minute 0) (second 0) (millisecond 0))

(defun %epoch-ms (year month day hour minute second millisecond)
  "Calendar fields as epoch milliseconds, offset from UTC."
  (+ (* (%days-from-civil year month day) +ms-per-day+)
     (* hour 3600000) (* minute 60000) (* second 1000) millisecond))

;;; ---------------------------------------------------------------------------
;;; Readers
;;; ---------------------------------------------------------------------------

(defparameter +offset-instant-scanner+
  (ppcre:create-scanner
   (concatenate 'string
                "^(\\d{4})-(\\d{2})-(\\d{2})"
                "T(\\d{2}):(\\d{2}):(\\d{2})"
                "(?:\\.(\\d{1,3}))?(Z|([+-])"
                "(\\d{2}):(\\d{2}))$"))
  "RFC 3339 with an explicit zone; the fraction is optional.")

(defparameter +canonical-utc-scanner+
  (ppcre:create-scanner
   "^(?!0000)\\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\\d|3[01])T(?:[01]\\d|2[0-3]):[0-5]\\d:[0-5]\\d\\.\\d{3}Z$")
  "The canonical four-digit-year UTC profile a durable record carries.")

(defparameter +local-date-scanner+
  (ppcre:create-scanner "^(\\d{4})-(\\d{2})-(\\d{2})$"))

(defparameter +local-time-scanner+
  (ppcre:create-scanner
   "^(\\d{2}):(\\d{2}):(\\d{2})(?:\\.(\\d{1,3}))?$"))

(defun %group-number (groups index)
  "GROUPS' INDEX-th capture as an integer."
  (let ((value (aref groups index)))
    (unless value (error "Missing regex group ~a" index))
    (parse-integer value)))

(defun %fractional-milliseconds (groups index)
  "An optional one-to-three digit fraction at INDEX normalized to milliseconds."
  (let ((fraction (aref groups index)))
    (if (null fraction)
        0
        (parse-integer (subseq (concatenate 'string fraction "000") 0 3)))))

(defun parse-offset-instant (value)
  "VALUE parsed as an RFC 3339 instant whose numeric offset is part of the input.

Answers an accepted epoch, or a rejection: `:not-rfc3339', `:out-of-range',
`:not-a-calendar-date', or `:invalid-numeric-offset'.  A bare `Z' and an explicit
numeric offset are both accepted, and the offset is subtracted from the written
wall-clock value; a negative zero offset is refused."
  (multiple-value-bind (match groups)
      (and (stringp value) (ppcre:scan-to-strings +offset-instant-scanner+ value))
    (declare (ignore match))
    (unless groups
      (return-from parse-offset-instant (%rejected :not-rfc3339)))
    (let ((year (%group-number groups 0))
          (month (%group-number groups 1))
          (day (%group-number groups 2))
          (hour (%group-number groups 3))
          (minute (%group-number groups 4))
          (second (%group-number groups 5))
          (millisecond (%fractional-milliseconds groups 6)))
      (when (or (zerop year) (> hour 23) (> minute 59) (> second 59))
        (return-from parse-offset-instant (%rejected :out-of-range)))
      (unless (%calendar-date-p year month day)
        (return-from parse-offset-instant (%rejected :not-a-calendar-date)))
      (let ((local-epoch (%epoch-ms year month day hour minute second millisecond)))
        (when (string= (aref groups 7) "Z")
          (return-from parse-offset-instant (%accepted local-epoch)))
        (let ((sign (aref groups 8))
              (offset-hour (%group-number groups 9))
              (offset-minute (%group-number groups 10)))
          (when (or (> offset-hour 23) (> offset-minute 59)
                    (and (string= sign "-") (zerop offset-hour) (zerop offset-minute)))
            (return-from parse-offset-instant (%rejected :invalid-numeric-offset)))
          (let ((direction (if (string= sign "+") 1 -1)))
            (%accepted (- local-epoch
                          (* direction (+ (* offset-hour 60) offset-minute) 60000)))))))))

(defun parse-local-calendar (date time)
  "DATE and TIME read strictly as local calendar fields, without a process zone.

Answers accepted `:time' (a LOCAL-CALENDAR-TIME), or `:malformed',
`:out-of-range', or `:not-a-calendar-date'."
  (multiple-value-bind (date-match date-groups)
      (and (stringp date) (ppcre:scan-to-strings +local-date-scanner+ date))
    (declare (ignore date-match))
    (multiple-value-bind (time-match time-groups)
        (and (stringp time) (ppcre:scan-to-strings +local-time-scanner+ time))
      (declare (ignore time-match))
      (unless (and date-groups time-groups)
        (return-from parse-local-calendar (%rejected :malformed)))
      (let ((year (%group-number date-groups 0))
            (month (%group-number date-groups 1))
            (day (%group-number date-groups 2))
            (hour (%group-number time-groups 0))
            (minute (%group-number time-groups 1))
            (second (%group-number time-groups 2))
            (millisecond (%fractional-milliseconds time-groups 3)))
        (when (or (zerop year) (> hour 23) (> minute 59) (> second 59))
          (return-from parse-local-calendar (%rejected :out-of-range)))
        (unless (%calendar-date-p year month day)
          (return-from parse-local-calendar (%rejected :not-a-calendar-date)))
        (list :kind :accepted
              :time (make-local-calendar-time :year year :month month :day day
                                              :hour hour :minute minute :second second
                                              :millisecond millisecond))))))

(defun four-digit-year-epoch (value)
  "VALUE validated as the canonical four-digit-year RFC 3339 UTC instant.

The accepted profile carries exactly three fractional digits and a `Z'; every year
from 0001 through 9999 whose calendar date exists is representable.  Answers the
epoch, or `:not-rfc3339' for another shape and `:not-a-calendar-date' for a shape
whose fields name no real instant."
  (unless (and (stringp value) (ppcre:scan +canonical-utc-scanner+ value))
    (return-from four-digit-year-epoch (%rejected :not-rfc3339)))
  (let* ((year (parse-integer value :start 0 :end 4))
         (month (parse-integer value :start 5 :end 7))
         (day (parse-integer value :start 8 :end 10))
         (hour (parse-integer value :start 11 :end 13))
         (minute (parse-integer value :start 14 :end 16))
         (second (parse-integer value :start 17 :end 19))
         (millisecond (parse-integer value :start 20 :end 23))
         (epoch (%epoch-ms year month day hour minute second millisecond)))
    (unless (and (%calendar-date-p year month day)
                 (is-four-digit-year-instant epoch))
      (return-from four-digit-year-epoch (%rejected :not-a-calendar-date)))
    (%accepted epoch)))

(defun is-four-digit-year-instant (epoch)
  "Whether EPOCH is an integer inside the four-digit-year range."
  (and (integerp epoch)
       (<= +min-four-digit-year-ms+ epoch +max-four-digit-year-ms+)))

(defun format-four-digit-year-instant (epoch)
  "EPOCH as the canonical four-digit-year RFC 3339 UTC instant, or NIL.

The bound check runs first, so a caller that compares the answer with a decision
time never formats an unrepresentable instant."
  (unless (is-four-digit-year-instant epoch)
    (return-from format-four-digit-year-instant nil))
  (multiple-value-bind (days remainder) (floor epoch +ms-per-day+)
    (multiple-value-bind (year month day) (%civil-from-days days)
      (let* ((hour (floor remainder 3600000))
             (minute (floor (mod remainder 3600000) 60000))
             (second (floor (mod remainder 60000) 1000))
             (millisecond (mod remainder 1000)))
        (format nil "~4,'0d-~2,'0d-~2,'0dT~2,'0d:~2,'0d:~2,'0d.~3,'0dZ"
                year month day hour minute second millisecond)))))
