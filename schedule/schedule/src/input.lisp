;;;; input.lisp --- Schedule input validation
;;;;
;;;; Port of the input-facing half of `packages/schedule/schedule/src/domain.ts':
;;;; the error taxonomy, the title rule, the time-zone selector, an explicit-offset
;;;; instant, and a local `at' resolved through a zone.
;;;;
;;;; Differences from the original:
;;;;   Zones are validated by shape, resolved only for UTC and fixed offsets
;;;;     The original canonicalizes through `Intl.DateTimeFormat', which reads the
;;;;     platform's IANA database.  A Lisp image has no such database, so
;;;;     `CANONICALIZE-TIME-ZONE' checks the IANA *shape* and answers it unchanged,
;;;;     while `RESOLVE-LOCAL-INSTANT' accepts only `UTC' and fixed offsets; an IANA
;;;;     name is refused with a message that says a database is required.  The gap
;;;;     is explicit rather than silently off by an hour.
;;;;   Instants are epoch milliseconds
;;;;     `Temporal.Instant.epochMilliseconds' becomes integer arithmetic on
;;;;     `ENCODE-UNIVERSAL-TIME'.

(in-package #:eikonal.harness.schedule.schedule)

(alexandria:define-constant +max-title-length+ 120
  :test #'equalp
  :documentation "Longest stored task title.")

(alexandria:define-constant +min-every-interval-seconds+ 60
  :test #'equalp
  :documentation "Fixed lower bound for a fixed-rate reminder.")

(alexandria:define-constant +cron-search-horizon-years+ 400
  :test #'equalp
  :documentation "Longest cron date search, in years: the Gregorian calendar repeats every 400.")

(defparameter +iana-zone-scanner+
  (ppcre:create-scanner "^[A-Za-z][A-Za-z0-9_+.-]*(?:/[A-Za-z0-9_+.-]+)+$")
  "The shape of an IANA Area/Location zone name.")

(defparameter +offset-instant-scanner+
  (ppcre:create-scanner
   "^(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})(?:\\.(\\d{1,3}))?(Z|([+-])(\\d{2}):(\\d{2}))$")
  "An explicit-offset instant, with an optional fractional second.")

(define-condition schedule-input-error (error)
  ((code :initarg :code :reader schedule-input-error-code)
   (message :initarg :message :reader schedule-input-error-message))
  (:report (lambda (condition stream)
             (write-string (schedule-input-error-message condition) stream))))

(define-condition schedule-log-error (error)
  ((message :initarg :message :reader schedule-log-error-message))
  (:report (lambda (condition stream)
             (write-string (schedule-log-error-message condition) stream))))

(defun schedule-title (title)
  "TITLE trimmed and validated, or a refusal.

A missing, blank-after-trim, or over-long title is refused; a name is never derived
from the instruction."
  (unless (and (stringp title) (plusp (length (string-trim '(#\Space #\Tab) title))))
    (error 'schedule-input-error
           :code :invalid-prompt
           :message "title is required and must be non-empty after trimming."))
  (let ((normalized (string-trim '(#\Space #\Tab) title)))
    (when (> (length normalized) +max-title-length+)
      (error 'schedule-input-error
             :code :invalid-prompt
             :message (format nil "title must be at most ~a characters." +max-title-length+)))
    normalized))

(defun canonicalize-time-zone (value)
  "VALUE checked as a `UTC' or IANA Area/Location selector, answered unchanged.

The shape is what is validated; resolving an IANA name needs a database this port
does not carry."
  (unless (and (stringp value)
               (plusp (length value))
               (equal value (string-trim '(#\Space #\Tab) value))
               (or (equal value "UTC")
                   (ppcre:scan +iana-zone-scanner+ value)))
    (error 'schedule-input-error
           :code :invalid-time-zone
           :message "time_zone must be UTC or a valid IANA Area/Location name."))
  value)

(defparameter +unix-epoch+ (encode-universal-time 0 0 0 1 1 1970 0))

(defun %epoch-ms (year month day hour minute second milliseconds)
  (let ((universal (encode-universal-time second minute hour day month year 0)))
    (+ (* 1000 (- universal +unix-epoch+)) milliseconds)))

(defun parse-offset-instant (value)
  "VALUE parsed as epoch milliseconds.

An explicit offset (`Z', `+HH:MM', `-HH:MM') is required; zero is never negative."
  (unless (and (stringp value) (ppcre:scan +offset-instant-scanner+ value))
    (error 'schedule-input-error
           :code :invalid-rule
           :message "The at instant must be an explicit-offset timestamp."))
  (multiple-value-bind (match groups)
      (ppcre:scan-to-strings +offset-instant-scanner+ value)
    (declare (ignore match))
    (let* ((year (parse-integer (aref groups 0)))
           (month (parse-integer (aref groups 1)))
           (day (parse-integer (aref groups 2)))
           (hour (parse-integer (aref groups 3)))
           (minute (parse-integer (aref groups 4)))
           (second (parse-integer (aref groups 5)))
           (fraction (aref groups 6))
           (milliseconds (if fraction
                             (let ((digits (concatenate 'string fraction "000")))
                               (parse-integer (subseq digits 0 3)))
                             0))
           (zone (aref groups 7))
           (sign (aref groups 8))
           (offset-hours (and sign (parse-integer (aref groups 9))))
           (offset-minutes (and sign (parse-integer (aref groups 10)))))
      (cond
        ((equal zone "Z")
         (%epoch-ms year month day hour minute second milliseconds))
        ((and sign (or (> offset-hours 23) (> offset-minutes 59)))
         (error 'schedule-input-error
                :code :invalid-rule
                :message "The at numeric offset is invalid."))
        ((and (equal sign "-") (zerop offset-hours) (zerop offset-minutes))
         (error 'schedule-input-error
                :code :invalid-rule
                :message "The at numeric offset is invalid."))
        (t
         (let ((local (%epoch-ms year month day hour minute second milliseconds))
               (direction (if (equal sign "+") 1 -1)))
           (- local (* direction (+ (* offset-hours 60) offset-minutes) 60 1000))))))))

(defun %parse-fixed-zone (zone)
  "ZONE as an offset in seconds, or NIL when it is not UTC or a fixed offset."
  (cond
    ((equal zone "UTC") 0)
    ((and (> (length zone) 3)
          (member (char zone 0) '(#\+ #\-))
          (let ((rest (remove #\: (subseq zone 1))))
            (and (member (length rest) '(2 4)) (every #'digit-char-p rest))))
     (let* ((sign (if (char= (char zone 0) #\-) -1 1))
            (rest (remove #\: (subseq zone 1)))
            (hours (parse-integer (subseq rest 0 2)))
            (minutes (if (> (length rest) 2) (parse-integer (subseq rest 2)) 0)))
       (* sign (+ (* hours 3600) (* minutes 60)))))
    (t nil)))

(defun resolve-local-instant (year month day hour minute second zone)
  "The epoch milliseconds of a local wall-clock time in ZONE.

An IANA name is refused: converting it needs a database this port does not carry."
  ;; A local wall-clock time only resolves for a zone with a fixed offset; the
  ;; selector shape (UTC or IANA) is separate and does not carry an offset.
  (let ((offset (%parse-fixed-zone zone)))
    (unless offset
      (error 'schedule-input-error
             :code :invalid-time-zone
             :message (format nil "time_zone ~s needs the IANA database, which this port does not carry; use UTC or a fixed offset such as +08:00." zone)))
    (- (%epoch-ms year month day hour minute second 0) (* offset 1000))))

(defun parse-at-input (at)
  "AT as epoch milliseconds.

AT is either an explicit-offset string or a plist of `:date' (`YYYY-MM-DD'),
`:time' (`HH:MM:SS[.fff]'), and `:time-zone'."
  (cond
    ((stringp at) (parse-offset-instant at))
    ((consp at)
     (dolist (key '(:date :time :time-zone))
       (unless (member key at)
         (error 'schedule-input-error
                :code :invalid-rule
                :message "Local at must contain exactly date, time, and time_zone.")))
       (dolist (key '(:year :month :day))
         (declare (ignore key)))
     (let ((date (getf at :date)) (time (getf at :time)) (zone (getf at :time-zone)))
       (unless (and (stringp date) (stringp time))
         (error 'schedule-input-error
                :code :invalid-rule
                :message "Local at date and time must be strings."))
       (unless (stringp zone)
         (error 'schedule-input-error
                :code :invalid-time-zone
                :message "time_zone must be a string."))
       (let ((date-parts (uiop:split-string date :separator "-"))
             (time-parts (uiop:split-string time :separator ":")))
         (unless (and (= 3 (length date-parts)) (= 3 (length time-parts)))
           (error 'schedule-input-error
                  :code :invalid-rule
                  :message "Local at date and time must be calendar values."))
         (resolve-local-instant (parse-integer (first date-parts))
                                (parse-integer (second date-parts))
                                (parse-integer (third date-parts))
                                (parse-integer (first time-parts))
                                (parse-integer (second time-parts))
                                (parse-integer (third time-parts))
                                zone))))
    (t
     (error 'schedule-input-error
            :code :invalid-rule
            :message "at must be an explicit-offset string or local calendar object."))))

(defun format-offset-instant (epoch-ms)
  "EPOCH-MS as an explicit UTC instant, the form the durable log stores."
  (multiple-value-bind (second minute hour day month year)
      (decode-universal-time (+ +unix-epoch+ (floor epoch-ms 1000)) 0)
    (format nil "~4,'0d-~2,'0d-~2,'0dT~2,'0d:~2,'0d:~2,'0d.~3,'0dZ"
            year month day hour minute second (mod epoch-ms 1000))))

;;; ---------------------------------------------------------------------------
;;; The fixed-rate rule
;;; ---------------------------------------------------------------------------

(defparameter +min-four-digit-year-ms+
  (let ((universal (encode-universal-time 0 0 0 1 1 1 0)))
    (* 1000 (- universal +unix-epoch+)))
  "The earliest representable four-digit-year instant: 0001-01-01T00:00:00Z.")

(defparameter +max-four-digit-year-ms+
  (let ((universal (encode-universal-time 59 59 23 31 12 9999 0)))
    (* 1000 (- universal +unix-epoch+)))
  "The latest representable four-digit-year instant: 9999-12-31T23:59:59Z.")

(defun validate-every-seconds (every-seconds)
  "EVERY-SECONDS validated against the fixed lower bound."
  (unless (and (integerp every-seconds)
               (>= every-seconds +min-every-interval-seconds+))
    (error 'schedule-input-error
           :code :frequency-too-high
           :message (format nil "every interval must be at least ~a seconds."
                            +min-every-interval-seconds+)))
  every-seconds)

(defun resolve-every-occurrence (record accepted-at)
  "The latest due occurrence and the first strictly future target of a fixed-rate rule.

RECORD is `(:scheduled-at INSTANT :every-seconds N)'.  Answers a plist of
`:occurrence-at' and, when representable, `:next-scheduled-at'."
  (let ((target (parse-offset-instant (getf record :scheduled-at))))
    (unless (and (integerp accepted-at)
                 (<= +min-four-digit-year-ms+ accepted-at)
                 (<= accepted-at +max-four-digit-year-ms+))
      (error 'schedule-log-error
             :message "every acceptedAt must be a representable four-digit-year instant"))
    (let ((interval (* 1000 (getf record :every-seconds))))
      (unless (and (integerp interval) (plusp interval))
        (error 'schedule-log-error
               :message "every interval milliseconds must be a positive safe integer"))
      (when (< accepted-at target)
        (error 'schedule-log-error
               :message "every dispatch cannot precede the active scheduledAt"))
      (let* ((steps (floor (- accepted-at target) interval))
             (occurrence (+ target (* steps interval))))
        (unless (<= target occurrence accepted-at)
          (error 'schedule-log-error
                 :message "every occurrence arithmetic must stay within the accepted interval"))
        (let ((next (+ occurrence interval)))
          (append (list :occurrence-at (format-offset-instant occurrence))
                  (when (<= next +max-four-digit-year-ms+)
                    (list :next-scheduled-at (format-offset-instant next)))))))))

;;; ---------------------------------------------------------------------------
;;; Record creation
;;; ---------------------------------------------------------------------------

(defun %normalized-prompt (prompt)
  "PROMPT trimmed, or a refusal when it is empty."
  (let ((normalized (and (stringp prompt)
                         (string-trim '(#\Space #\Tab #\Newline #\Return) prompt))))
    (unless (and normalized (plusp (length normalized)))
      (error 'schedule-input-error
             :code :invalid-prompt
             :message "prompt must be non-empty after trimming."))
    normalized))

(defun future-instant (epoch-ms now)
  "EPOCH-MS as a strict-future, four-digit-year UTC instant.

Signals `:time-out-of-range' for an unrepresentable instant and `:not-future' for
one that is not strictly after NOW."
  (unless (and (integerp now)
               (integerp epoch-ms)
               (<= +min-four-digit-year-ms+ epoch-ms)
               (<= epoch-ms +max-four-digit-year-ms+))
    (error 'schedule-input-error
           :code :time-out-of-range
           :message "The scheduled time must be representable as a four-digit-year RFC 3339 UTC instant."))
  (when (<= epoch-ms now)
    (error 'schedule-input-error
           :code :not-future
           :message "The scheduled time must be strictly in the future."))
  (format-offset-instant epoch-ms))

(defun create-after-schedule-record (id prompt after-seconds now title)
  "The durable record for a relative reminder.

AFTER-SECONDS is a positive integer delay from NOW; TITLE and PROMPT are validated
before the target is computed."
  (let ((normalized (%normalized-prompt prompt)))
    (unless (and (integerp after-seconds) (plusp after-seconds))
      (error 'schedule-input-error
             :code :invalid-rule
             :message "after_seconds must be a positive safe integer."))
    (let ((target (+ now (* after-seconds 1000))))
      (list :id id
            :kind :after
            :title (schedule-title title)
            :prompt normalized
            :after-seconds after-seconds
            :scheduled-at (future-instant target now)))))

(defun create-at-schedule-record (id prompt at now title)
  "The durable record for an absolute reminder.

AT is either an explicit-offset string or the local calendar plist; the target is
resolved before it is required to be strictly in the future."
  (let ((normalized (%normalized-prompt prompt)))
    (list :id id
          :kind :at
          :title (schedule-title title)
          :prompt normalized
          :scheduled-at (future-instant (parse-at-input at) now))))
