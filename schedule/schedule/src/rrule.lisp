;;;; rrule.lisp --- the RRULE timing the host-task model accepts
;;;;
;;;; Port of the subset of `packages/schedule/schedule/src/domain.ts' that parses
;;;; one `DTSTART' line plus one `RRULE' line and answers the next occurrence.
;;;;
;;;; Differences from the original:
;;;;   No IANA database
;;;;     A `TZID' must be `UTC' or a fixed offset (`+08:00'), the same narrowing the
;;;;     daily and weekly rules already take (`wall.lisp:22-29'); an IANA name is
;;;;     refused with the same reason.
;;;;   Four frequencies only
;;;;     `DAILY', `WEEKLY', `MONTHLY', and `YEARLY' with `INTERVAL', `BYDAY'
;;;;     (weekly only), `COUNT', and `UNTIL'.  The other frequencies are refused as
;;;;     unsupported rather than guessed at.
;;;;   Enumeration is bounded
;;;;     The walk stops after +RRULE-MAX-STEPS+ candidates, so a rule that never
;;;;     matches answers NIL instead of looping.

(in-package #:eikonal.harness.schedule.schedule)

(alexandria:define-constant +rrule-max-steps+ 200000
  :test #'equalp
  :documentation "How many candidate occurrences one search may consider before giving up.")

(alexandria:define-constant +rrule-weekdays+ '(("MO" . 1) ("TU" . 2) ("WE" . 3) ("TH" . 4) ("FR" . 5) ("SA" . 6) ("SU" . 7))
  :test #'equalp
  :documentation "The RRULE weekday tokens, numbered Monday through Sunday.")

(defun %rrule-error (format-string &rest arguments)
  (error 'schedule-input-error
         :code :invalid-rule
         :message (apply #'format nil format-string arguments)))

(defun %rrule-lines (text)
  "TEXT as its non-empty lines, trimmed."
  (remove-if (lambda (line) (zerop (length line)))
             (mapcar (lambda (line) (string-trim '(#\Space #\Tab #\Return) line))
                     (uiop:split-string text :separator '(#\Newline)))))

(defun %parse-rrule-date (value)
  "VALUE as `YYYYMMDDTHHMMSS' with optional trailing Z.

Answers (VALUES YEAR MONTH DAY HOUR MINUTE SECOND) or NIL."
  (let* ((z (and (plusp (length value)) (char-equal (char value (1- (length value))) #\Z)))
         (body (if z (subseq value 0 (1- (length value))) value)))
    (when (and (= 15 (length body))
               (char= (char body 8) #\T)
               (every #'digit-char-p (concatenate 'string (subseq body 0 8)
                                                  (subseq body 9))))
      (let ((year (parse-integer body :start 0 :end 4))
            (month (parse-integer body :start 4 :end 6))
            (day (parse-integer body :start 6 :end 8))
            (hour (parse-integer body :start 9 :end 11))
            (minute (parse-integer body :start 11 :end 13))
            (second (parse-integer body :start 13 :end 15)))
        (when (and (<= 1 month 12) (<= 1 day 31)
                   (<= 0 hour 23) (<= 0 minute 59) (<= 0 second 59))
          (values year month day hour minute second))))))

(defun %parse-dtstart (line)
  "LINE as `DTSTART[;TZID=ZONE]:DATE', answering (VALUES WALL-EPOCH ZONE-OFFSET).

WALL-EPOCH is the date read as if UTC, so callers subtract the zone to get the
instant."
  (let* ((colon (position #\: line :from-end t))
         (head (and colon (subseq line 0 colon)))
         (date (and colon (subseq line (1+ colon)))))
    (unless (and head (>= (length head) 7) (string-equal "DTSTART" head :end2 7))
      (%rrule-error "DTSTART must be `DTSTART[;TZID=zone]:YYYYMMDDTHHMMSS'"))
    (let ((params (string-left-trim ";" (subseq head 7))))
      (multiple-value-bind (year month day hour minute second)
          (%parse-rrule-date date)
        (unless year
          (%rrule-error "DTSTART date ~s is not YYYYMMDDTHHMMSS" date))
        (let ((zone-name
                (cond
                  ((zerop (length params)) "UTC")
                  ((and (> (length params) 5) (string-equal "TZID=" params :end2 5))
                   (subseq params 5))
                  (t (%rrule-error "DTSTART parameters must be TZID only, got ~s" params)))))
          (let ((offset (%parse-fixed-zone zone-name)))
            (unless offset
              (error 'schedule-input-error
                     :code :invalid-time-zone
                     :message (format nil
                                      "TZID ~s needs the IANA database, which this port does not carry; use UTC or a fixed offset such as +08:00."
                                      zone-name)))
            (values (%epoch-ms year month day hour minute second 0) offset)))))))

(defun %rrule-weekday-number (token)
  (let ((entry (assoc token +rrule-weekdays+ :test #'string-equal)))
    (unless entry
      (%rrule-error "BYDAY token ~s is not a weekday" token))
    (cdr entry)))

(defun %parse-rrule-body (body)
  "BODY as a plist: `:freq', `:interval', `:byday', `:count', `:until'."
  (let ((rule (list :interval 1 :byday '())))
    (dolist (part (uiop:split-string body :separator ";"))
      (let* ((equals (position #\= part))
             (key (and equals (subseq part 0 equals)))
             (value (and equals (subseq part (1+ equals)))))
        (unless (and key value (plusp (length value)))
          (%rrule-error "RRULE part ~s is not KEY=VALUE" part))
        (cond
          ((string-equal key "FREQ")
           (setf (getf rule :freq) (string-upcase value)))
          ((string-equal key "INTERVAL")
           (let ((interval (ignore-errors (parse-integer value))))
             (unless (and interval (plusp interval))
               (%rrule-error "INTERVAL must be a positive integer"))
             (setf (getf rule :interval) interval)))
          ((string-equal key "BYDAY")
           (setf (getf rule :byday)
                 (sort (mapcar #'%rrule-weekday-number
                               (uiop:split-string value :separator ","))
                       #'<)))
          ((string-equal key "COUNT")
           (let ((count (ignore-errors (parse-integer value))))
             (unless (and count (plusp count))
               (%rrule-error "COUNT must be a positive integer"))
             (setf (getf rule :count) count)))
          ((string-equal key "UNTIL")
           (multiple-value-bind (year month day hour minute second)
               (%parse-rrule-date (string-upcase value))
             (unless year
               (%rrule-error "UNTIL ~s is not YYYYMMDDTHHMMSS" value))
             (setf (getf rule :until)
                   (%epoch-ms year month day hour minute second 0))))
          ((string-equal key "WKST")
           (unless (string-equal value "MO")
             (%rrule-error "WKST other than MO is not supported")))
          (t (%rrule-error "RRULE part ~s is not supported" key)))))
    (unless (getf rule :freq)
      (%rrule-error "RRULE must name FREQ"))
    (unless (member (getf rule :freq) '("DAILY" "WEEKLY" "MONTHLY" "YEARLY")
                    :test #'equal)
      (%rrule-error "FREQ ~s is not supported" (getf rule :freq)))
    (when (and (getf rule :byday) (not (equal (getf rule :freq) "WEEKLY")))
      (%rrule-error "BYDAY is only supported with FREQ=WEEKLY"))
    rule))

(defun parse-rrule (text)
  "TEXT as an RRULE timing: one DTSTART line and one RRULE line.

Answers `(:EPOCH WALL-EPOCH :ZONE OFFSET-SECONDS :FREQ … :INTERVAL … :BYDAY …
[:COUNT …] [:UNTIL …])'.  Signals SCHEDULE-INPUT-ERROR with `:INVALID-RULE' or
`:INVALID-TIME-ZONE'."
  (unless (stringp text)
    (%rrule-error "rrule must be a string"))
  (let ((start-epoch nil) (zone nil) (rule nil))
    (dolist (line (%rrule-lines text))
      (cond
        ((and (>= (length line) 7) (string-equal "DTSTART" line :end2 7))
         (when start-epoch (%rrule-error "rrule must carry exactly one DTSTART line"))
         (multiple-value-setq (start-epoch zone) (%parse-dtstart line)))
        ((and (> (length line) 6) (string-equal "RRULE" line :end2 5)
              (char= (char line 5) #\:))
         (when rule (%rrule-error "rrule must carry exactly one RRULE line"))
         (setf rule (%parse-rrule-body (subseq line 6))))
        (t (%rrule-error "unexpected rrule line ~s" line))))
    (unless start-epoch
      (%rrule-error "rrule must carry one DTSTART line"))
    (unless rule
      (%rrule-error "rrule must carry one RRULE line"))
    (list* :epoch start-epoch :zone zone rule)))

;;; ---------------------------------------------------------------------------
;;; Occurrence enumeration
;;; ---------------------------------------------------------------------------

(defun %leap-year-p (year)
  (or (zerop (mod year 400))
      (and (zerop (mod year 4)) (not (zerop (mod year 100))))))

(defun %days-in-month (year month)
  (case month
    ((1 3 5 7 8 10 12) 31)
    ((4 6 9 11) 30)
    (2 (if (%leap-year-p year) 29 28))
    (t 0)))

(defun %weekday-number (year month day)
  "DAY's ISO weekday: Monday 1 through Sunday 7."
  ;; CL numbers Monday 0 through Sunday 6; RRULE numbers Sunday 7.
  (1+ (nth-value 6 (decode-universal-time
                    (encode-universal-time 0 0 12 day month year) 0))))

(defun %add-days (year month day days)
  "(VALUES YEAR MONTH DAY) advanced by DAYS.

The round trip goes through the same epoch arithmetic the rest of the package
uses, so it does not depend on the host's local time zone."
  (multiple-value-bind (second minute hour date month-number year-number)
      (%local-fields (+ (%epoch-ms year month day 12 0 0 0) (* 86400000 days)) 0)
    (declare (ignore second minute hour))
    (values year-number month-number date)))

(defun %rule-clock (rule)
  "RULE's DTSTART wall clock, as (VALUES SECOND MINUTE HOUR)."
  (multiple-value-bind (second minute hour) (%local-fields (getf rule :epoch) 0)
    (declare (ignore))
    (values second minute hour)))

(defun %local-day-epoch (rule year month day)
  "The instant of DAY's DTSTART clock in RULE's zone, or NIL when DAY is invalid."
  (when (<= 1 day (%days-in-month year month))
    (multiple-value-bind (second minute hour) (%rule-clock rule)
      (- (%epoch-ms year month day hour minute second 0) (* (getf rule :zone) 1000)))))

(defun %rrule-candidates (rule)
  "A closure answering RULE's occurrences in ascending order, or NIL at the end."
  (let* ((freq (getf rule :freq))
         (interval (getf rule :interval))
         (count (getf rule :count))
         (until (getf rule :until))
         (dtstart (getf rule :epoch))
         (emitted 0)
         (steps 0)
         (done nil))
    (multiple-value-bind (second minute hour day month year)
        (%local-fields dtstart 0)
      (declare (ignore second minute hour))
      (let ((day-index 0)
            (week 0)
            (weekday-index 0)
            (month-index 0)
            (year-index 0))
        (labels ((monthly-epoch ()
                   (let* ((total (+ (* year 12) (1- month) (* month-index interval)))
                          (y (floor total 12))
                          (m (1+ (mod total 12))))
                     (incf month-index)
                     (%local-day-epoch rule y m day)))
                 (yearly-epoch ()
                   (let ((epoch (%local-day-epoch rule (+ year (* year-index interval))
                                                  month day)))
                     (incf year-index)
                     epoch))
                 (weekly-epoch ()
                   (let ((byday (or (getf rule :byday)
                                    (list (%weekday-number year month day)))))
                     (when (>= weekday-index (length byday))
                       (setf weekday-index 0)
                       (incf week))
                     (multiple-value-bind (monday-y monday-m monday-d)
                         (%add-days year month day
                                    (- 1 (%weekday-number year month day)))
                       (declare (ignore monday-y monday-m monday-d))
                       (let ((target (+ (* week interval 7)
                                        (1- (nth weekday-index byday)))))
                         (incf weekday-index)
                         (multiple-value-bind (y m d)
                             (%add-days year month day
                                        (+ (- 1 (%weekday-number year month day)) target))
                           (%local-day-epoch rule y m d))))))
                 (next-epoch ()
                   (case (intern freq :keyword)
                     (:daily (let ((off (* day-index interval)))
                               (incf day-index)
                               (multiple-value-bind (y m d) (%add-days year month day off)
                                 (%local-day-epoch rule y m d))))
                     (:weekly (weekly-epoch))
                     ;; A month may lack the day (the 31st) and a year may lack
                     ;; February 29; those candidates are skipped, not fatal.
                     (:monthly (loop for epoch = (monthly-epoch)
                                     when epoch return epoch))
                     (:yearly (loop for epoch = (yearly-epoch)
                                    when epoch return epoch)))))
          (lambda ()
            (loop
              (when done (return nil))
              (incf steps)
              (when (> steps +rrule-max-steps+)
                (setf done t)
                (return nil))
              (let ((candidate (next-epoch)))
                (cond
                  ((null candidate) (setf done t) (return nil))
                  ((< candidate dtstart) nil)
                  ((and until (> candidate until))
                   (setf done t)
                   (return nil))
                  ((and count (>= emitted count))
                   (setf done t)
                   (return nil))
                  (t (incf emitted)
                     (return candidate)))))))))))

(defun rrule-next-occurrence (rule after)
  "The first RULE occurrence strictly after AFTER (epoch ms), or NIL."
  (let ((next (%rrule-candidates rule)))
    (loop for occurrence = (funcall next)
          while occurrence
          when (> occurrence after)
            do (return occurrence))))
