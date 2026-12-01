;;;; input.lisp --- the model's arguments normalized into filters
;;;;
;;;; Port of `packages/experimental/tool-session-query/src/input.ts': the literal query
;;;; normalization, the exact ISO-8601 timestamp parser, and the two range builders the
;;;; search tools use.
;;;;
;;;; Differences from the original:
;;;;   A failure is a condition
;;;;     `SESSION-QUERY-TOOL-ERROR' carries the code the tool's boundary reports
;;;;     (`SESSION_QUERY_INVALID_QUERY' or `SESSION_QUERY_INVALID_WINDOW').
;;;;   Timestamps stay exact
;;;;     The original keeps a millisecond value plus the decimal digits below it, so a
;;;;     bound narrower than one millisecond can be compared exactly.  This port does the
;;;;     same: `EXACT-TIMESTAMP' is `(:millisecond N :remainder "…")'.
;;;;   The float step is explicit
;;;;     `nextUp'/'nextDown' move one representable double, which is how the original turns
;;;;     a sub-millisecond bound into an inclusive float range.  CL has no such primitive,
;;;;     so the significand is stepped directly.

(in-package #:eikonal.harness.experimental.tool-session-query)

(define-condition session-query-tool-error (error)
  ((message-text :initarg :message-text :reader session-query-tool-error-message)
   (code :initarg :code :reader session-query-tool-error-code))
  (:report (lambda (condition stream)
             (write-string (session-query-tool-error-message condition) stream))))

(defun %invalid-query (format-control &rest arguments)
  (error 'session-query-tool-error
         :code "SESSION_QUERY_INVALID_QUERY"
         :message-text (apply #'format nil format-control arguments)))

(defun %invalid-range (name detail)
  (error 'session-query-tool-error
         :code "SESSION_QUERY_INVALID_WINDOW"
         :message-text (format nil "~a ~a" name detail)))

;;; ---------------------------------------------------------------------------
;;; The literal query
;;; ---------------------------------------------------------------------------

(defun normalize-query (value)
  "VALUE trimmed with internal whitespace collapsed to one space.

The query is literal text, so normalizing it here is what makes two spellings of one
search the same search.  Empty text and NUL are refused: the first would match everything
and the second cannot appear in a JSON string's meaningful content."
  (unless (stringp value)
    (%invalid-query "session-search query must contain non-whitespace text"))
  (let* ((trimmed (string-trim '(#\Space #\Tab #\Newline #\Return) value))
         (collapsed (with-output-to-string (out)
                      (loop with previous-space = nil
                            for character across trimmed
                            do (if (member character '(#\Space #\Tab #\Newline #\Return))
                                   (unless previous-space (write-char #\Space out))
                                   (write-char character out))
                               (setf previous-space
                                     (member character '(#\Space #\Tab #\Newline #\Return)))))))
    (when (zerop (length collapsed))
      (%invalid-query "session-search query must contain non-whitespace text"))
    (when (find #\Null collapsed)
      (%invalid-query "session-search query must not contain NUL"))
    collapsed))

;;; ---------------------------------------------------------------------------
;;; Exact ISO-8601 timestamps
;;; ---------------------------------------------------------------------------

(defun exact-timestamp-millisecond (timestamp) (getf timestamp :millisecond))
(defun exact-timestamp-remainder (timestamp) (getf timestamp :remainder))

(defun %digits (text &optional (start 0) end)
  "TEXT's digits between START and END as an integer, or NIL when they are not digits."
  (let ((end (or end (length text))))
    (when (> end start)
      (handler-case (parse-integer text :start start :end end)
        (error () nil)))))

(alexandria:define-constant +days-in-month+ '(31 28 31 30 31 30 31 31 30 31 30 31)
  :test #'equalp
  :documentation "Days per month in a common year.")

(defun %leap-year-p (year)
  (and (zerop (mod year 4))
       (or (plusp (mod year 100)) (zerop (mod year 400)))))

(defun %days-in-month (year month)
  (if (and (= month 2) (%leap-year-p year))
      29
      (nth (1- month) +days-in-month+)))

(defun %timestamp-milliseconds (year month day hour minute second zulu-p offset-sign
                                offset-hour offset-minute)
  "The UTC milliseconds of the stated instant, applying the numeric offset."
  (let* ((days (loop for y from 1970 below year sum (if (%leap-year-p y) 366 365)))
         (days (+ days
                  (loop for m from 1 below month sum (%days-in-month year m))
                  (1- day)))
         (local-ms (+ (* days 86400000)
                      (* hour 3600000) (* minute 60000) (* second 1000)))
         (offset-ms (if (or zulu-p (null offset-sign))
                        0
                        (* (if (char= offset-sign #\-) -1 1)
                           (+ (* offset-hour 3600000) (* offset-minute 60000))))))
    (- local-ms offset-ms)))

(defun parse-iso-timestamp (name value)
  "VALUE parsed as an exact ISO-8601 timestamp with `Z' or a numeric offset.

Answers `(:millisecond N :remainder \"…\")', where the remainder is the decimal digits below
one millisecond with trailing zeroes removed — the original's exactness, which is what lets
a bound narrower than a millisecond be honoured.  A malformed timestamp and an impossible
one (month 13, 31 February, hour 24) are refused with different messages, because the first
is a spelling mistake and the second a wrong date."
  (unless (stringp value)
    (%invalid-range name "must be an ISO 8601 timestamp with Z or a numeric offset"))
  (let ((text (string-trim '(#\Space #\Tab) value)))
    (macrolet ((fail (message)
                 `(%invalid-range name ,message)))
      ;; `YYYY-MM-DDTHH:MM[:SS[.fff…]][Z|±HH:MM]'
      (unless (and (>= (length text) 17)
                   (char= (char text 4) #\-)
                   (char= (char text 7) #\-)
                   (char= (char text 10) #\T)
                   (char= (char text 13) #\:))
        (fail "must be an ISO 8601 timestamp with Z or a numeric offset"))
      (let* ((year (%digits text 0 4))
             (month (%digits text 5 7))
             (day (%digits text 8 10))
             (hour (%digits text 11 13))
             (minute (%digits text 14 16))
             (rest (subseq text 16))
             (second 0) (fraction "") (zulu nil) (offset-sign nil)
             (offset-hour 0) (offset-minute 0))
        (unless (and year month day hour minute)
          (fail "must be an ISO 8601 timestamp with Z or a numeric offset"))
        (cond
          ((and (plusp (length rest)) (char= (char rest 0) #\:))
           (setf second (%digits rest 1 3))
           (unless second (fail "must be a valid ISO 8601 timestamp"))
           (setf rest (subseq rest 3))
           (when (and (plusp (length rest)) (char= (char rest 0) #\.))
             (let ((end (or (position-if-not #'digit-char-p rest :start 1) (length rest))))
               (setf fraction (subseq rest 1 end)
                     rest (subseq rest end)))))
          (t (setf second 0)))
        (cond
          ((and (= (length rest) 1) (char-equal (char rest 0) #\Z)) (setf zulu t))
          ((and (= (length rest) 6)
                (member (char rest 0) '(#\+ #\-))
                (char= (char rest 3) #\:))
           (setf offset-sign (char rest 0)
                 offset-hour (%digits rest 1 3)
                 offset-minute (%digits rest 4 6))
           (unless (and offset-hour offset-minute)
             (fail "must be a valid ISO 8601 timestamp")))
          (t (fail "must be an ISO 8601 timestamp with Z or a numeric offset")))
        ;; Range checks.
        (unless (and (<= 1 month 12)
                     (<= 1 day (%days-in-month year month))
                     (<= 0 hour 23) (<= 0 minute 59) (<= 0 second 59)
                     (<= 0 offset-hour 23) (<= 0 offset-minute 59))
          (fail "must be a valid ISO 8601 timestamp"))
        (let* ((millisecond (if (< (length fraction) 3)
                                (* 1000 (parse-integer (concatenate 'string fraction
                                                                    (make-string (- 3 (length fraction))
                                                                                 :initial-element #\0))))
                                (parse-integer fraction :end 3)))
               (instant (%timestamp-milliseconds
                         year month day hour minute second zulu offset-sign
                         offset-hour offset-minute)))
          (list :millisecond (+ instant millisecond)
                :remainder (if (> (length fraction) 3)
                               (string-right-trim "0" (subseq fraction 3))
                               "")))))))

(defun compare-timestamps (left right)
  "−1, 0, or 1 as LEFT is before, equal to, or after RIGHT, exactly."
  (let ((left-ms (exact-timestamp-millisecond left))
        (right-ms (exact-timestamp-millisecond right)))
    (cond
      ((< left-ms right-ms) -1)
      ((> left-ms right-ms) 1)
      (t
       ;; Equal milliseconds: compare the digits below one millisecond, zero-padded so
       ;; `0.1' and `0.10' compare equal.
       (let* ((left-remainder (exact-timestamp-remainder left))
              (right-remainder (exact-timestamp-remainder right))
              (length (max (length left-remainder) (length right-remainder)))
              (left-padded (concatenate 'string left-remainder
                                        (make-string (- length (length left-remainder))
                                                     :initial-element #\0)))
              (right-padded (concatenate 'string right-remainder
                                         (make-string (- length (length right-remainder))
                                                      :initial-element #\0))))
         (cond
           ((equal left-padded right-padded) 0)
           ((string< left-padded right-padded) -1)
           (t 1)))))))

(defun %next-float (value direction)
  "VALUE stepped one representable double toward DIRECTION (+1 or -1)."
  (multiple-value-bind (significand exponent sign)
      (integer-decode-float (coerce value 'double-float))
    (let ((stepped (if (plusp direction) (1+ significand) (1- significand))))
      ;; Crossing zero changes the sign's meaning: stepping down from the smallest positive
      ;; double reaches zero, and below that the negative side.
      (cond
        ((and (minusp direction) (zerop stepped))
         (* sign 0.0d0))
        ((minusp stepped)
         (* (- sign) (scale-float (coerce (- stepped) 'double-float) exponent)))
        (t (* sign (scale-float (coerce stepped 'double-float) exponent)))))))

(defun timestamp-lower-bound (timestamp)
  "TIMESTAMP's inclusive lower bound as a double.

A whole-millisecond bound is its own value; a finer one starts just above it, because the
stored times are millisecond-resolution."
  (if (zerop (length (exact-timestamp-remainder timestamp)))
      (coerce (exact-timestamp-millisecond timestamp) 'double-float)
      (%next-float (exact-timestamp-millisecond timestamp) +1)))

(defun timestamp-upper-bound (timestamp)
  "TIMESTAMP's inclusive upper bound as a double."
  (if (zerop (length (exact-timestamp-remainder timestamp)))
      (coerce (exact-timestamp-millisecond timestamp) 'double-float)
      (%next-float (1+ (exact-timestamp-millisecond timestamp)) -1)))

;;; ---------------------------------------------------------------------------
;;; Ranges
;;; ---------------------------------------------------------------------------

(defun sequence-range (from to)
  "A sequence range clause, refusing negatives, non-integers, and an inverted range."
  (flet ((check (name value)
           (unless (and (integerp value) (<= 0 value))
             (%invalid-range name "must be a non-negative integer"))))
    (when from (check "sequence lower bound" from))
    (when to (check "sequence upper bound" to))
    (when (and from to (> from to))
      (%invalid-range "sequence" "from must be less than or equal to to"))
    (append (when from (list :from from))
            (when to (list :to to)))))

(defun timestamp-range (name from to)
  "A time range clause from two exact timestamps, or NIL when neither is stated."
  (when (or from to)
    (let* ((from-timestamp (when from (parse-iso-timestamp (format nil "~a_from" name) from)))
           (to-timestamp (when to (parse-iso-timestamp (format nil "~a_to" name) to))))
      (when (and from-timestamp to-timestamp
                 (plusp (compare-timestamps from-timestamp to-timestamp)))
        (%invalid-range name "from must be less than or equal to to"))
      (append (when from-timestamp (list :from (timestamp-lower-bound from-timestamp)))
              (when to-timestamp (list :to (timestamp-upper-bound to-timestamp)))))))
