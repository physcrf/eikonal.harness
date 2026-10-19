;;;; timestamp.lisp --- the durable timestamp a time-context reading carries
;;;;
;;;; Port of `packages/context/time-context/src/timestamp.ts': an ISO-shaped
;;;; timestamp with the numeric offset and the zone label in brackets.
;;;;
;;;; Differences from the original:
;;;;   Zones are UTC or fixed offsets
;;;;     The original hands the zone to `Intl.DateTimeFormat', which reads the
;;;;     platform's IANA database.  A Lisp image has no such database, so this port
;;;;     accepts `UTC' (or `Z') and fixed offsets such as `+08:00'/`-05:30'; an IANA
;;;;     name is refused with a message that says why, instead of being silently
;;;;     treated as the process zone.  That is the documented gap: a deployment
;;;;     needing Europe/Berlin must supply the offset itself.
;;;;   The fields are computed from the epoch
;;;;     `formatToParts' becomes integer arithmetic on the seconds since the epoch,
;;;;     shifted by the zone's offset.

(in-package #:eikonal.harness.context.time-context)

(defstruct (zone (:constructor %make-zone (label offset-seconds)))
  "A display zone: its label and its offset from UTC in seconds."
  (label "UTC" :read-only t)
  (offset-seconds 0 :read-only t))

(defun %offset-string (seconds)
  "SECONDS as `+HH:MM' or `-HH:MM'."
  (let* ((sign (if (minusp seconds) #\- #\+))
         (magnitude (abs seconds))
         (hours (floor magnitude 3600))
         (minutes (floor (mod magnitude 3600) 60)))
    (format nil "~c~2,'0d:~2,'0d" sign hours minutes)))

(defun parse-zone (name)
  "NAME parsed as a display zone.

`UTC' and `Z' are accepted, as is a fixed offset (`+08:00', `-05:30', `+0800').
An IANA name signals, because this port has no IANA database."
  (cond
    ((or (null name) (string-equal name "utc") (string-equal name "z"))
     (%make-zone "UTC" 0))
    ((and (plusp (length name)) (member (char name 0) '(#\+ #\-)))
     (let* ((sign (if (char= (char name 0) #\-) -1 1))
            (rest (remove #\: (subseq name 1))))
       (unless (and (member (length rest) '(2 4)) (every #'digit-char-p rest))
         (error "time-context: ~s is not a fixed offset like +08:00" name))
       (let* ((hours (parse-integer (subseq rest 0 2)))
              (minutes (if (> (length rest) 2) (parse-integer (subseq rest 2)) 0)))
         (when (or (> hours 23) (> minutes 59))
           (error "time-context: ~s is not a valid offset" name))
         (%make-zone (format nil "~a" (%offset-string (* sign (+ (* hours 3600) (* minutes 60)))))
                     (* sign (+ (* hours 3600) (* minutes 60)))))))
    (t
     (error "time-context: IANA zone ~s is unavailable in this port; use UTC or a fixed offset such as +08:00"
            name))))

(defparameter +unix-epoch+ (encode-universal-time 0 0 0 1 1 1970 0)
  "The universal-time of 1970-01-01T00:00:00Z.")

(defun %timestamp-fields (epoch-ms offset-seconds)
  "EPOCH-MS shifted by OFFSET-SECONDS as (SECOND MINUTE HOUR DAY MONTH YEAR)."
  (let* ((seconds (+ (floor epoch-ms 1000) offset-seconds))
         (universal (+ +unix-epoch+ seconds)))
    (multiple-value-bind (second minute hour day month year)
        (decode-universal-time universal 0) ; decode as UTC: the offset is already applied
      (values second minute hour day month year))))

(defun format-timestamp (epoch-ms zone)
  "EPOCH-MS as `YYYY-MM-DDTHH:MM:SS±HH:MM[LABEL]'."
  (multiple-value-bind (second minute hour day month year)
      (%timestamp-fields epoch-ms (zone-offset-seconds zone))
    (format nil "~4,'0d-~2,'0d-~2,'0dT~2,'0d:~2,'0d:~2,'0d~a[~a]"
            year month day hour minute second
            (%offset-string (zone-offset-seconds zone))
            (zone-label zone))))

(defun format-duration (elapsed-ms)
  "ELAPSED-MS as compact whole-second units (`1d 2h 3m 4s')."
  (let* ((total (floor (max 0 elapsed-ms) 1000))
         (days (floor total 86400))
         (rest (mod total 86400))
         (hours (floor rest 3600))
         (rest (mod rest 3600))
         (minutes (floor rest 60))
         (seconds (mod rest 60))
         (parts '()))
    (when (plusp days) (push (format nil "~ad" days) parts))
    (when (plusp hours) (push (format nil "~ah" hours) parts))
    (when (plusp minutes) (push (format nil "~am" minutes) parts))
    (push (format nil "~as" seconds) parts)
    (format nil "~{~a~^ ~}" (nreverse parts))))
