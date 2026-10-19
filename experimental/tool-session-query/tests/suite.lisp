;;;; suite.lisp --- query normalization and exact timestamps

(in-package #:eikonal.harness.experimental.tool-session-query/tests)

(def-suite tool-session-query-suite :description "The session-query tool's input.")

(in-suite tool-session-query-suite)

(defun code-of (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (session-query-tool-error (condition)
        (setf caught (session-query-tool-error-code condition))))
    caught))

;;; ---------------------------------------------------------------------------
;;; The literal query
;;;

(test a-query-is-trimmed-and-its-whitespace-collapsed
  (is (equal "find me" (normalize-query "  find   me  ")))
  (is (equal "a b" (normalize-query (format nil "a~c~cb" #\Tab #\Newline)))))

(test an-empty-or-nul-query-is-refused
  (is (equal "SESSION_QUERY_INVALID_QUERY" (code-of (lambda () (normalize-query "   ")))))
  (is (equal "SESSION_QUERY_INVALID_QUERY" (code-of (lambda () (normalize-query nil)))))
  (is (equal "SESSION_QUERY_INVALID_QUERY"
             (code-of (lambda () (normalize-query (format nil "a~cb" #\Null)))))))

;;; ---------------------------------------------------------------------------
;;; Exact timestamps
;;;

(test a-timestamp-answers-milliseconds-and-its-sub-millisecond-remainder
  (let ((timestamp (parse-iso-timestamp "t" "2026-01-02T03:04:05Z")))
    ;; 2026-01-02T03:04:05Z, computed from the epoch by the parser's own calendar.
    (is (= 1767323045000 (exact-timestamp-millisecond timestamp)))
    (is (equal "" (exact-timestamp-remainder timestamp))))
  ;; Fractional seconds keep the digits below one millisecond, without trailing zeroes.
  (let ((timestamp (parse-iso-timestamp "t" "2026-01-02T03:04:05.123456Z")))
    (is (= 123 (mod (exact-timestamp-millisecond timestamp) 1000)))
    (is (equal "456" (exact-timestamp-remainder timestamp))))
  (let ((timestamp (parse-iso-timestamp "t" "2026-01-02T03:04:05.1200Z")))
    (is (equal "" (exact-timestamp-remainder timestamp))))
  ;; A numeric offset shifts the instant; `+02:00' is two hours earlier in UTC.
  (let ((local (parse-iso-timestamp "t" "2026-01-02T03:04:05+02:00"))
        (utc (parse-iso-timestamp "t" "2026-01-02T01:04:05Z")))
    (is (= (exact-timestamp-millisecond local) (exact-timestamp-millisecond utc))))
  ;; Seconds may be omitted.
  (let ((short (parse-iso-timestamp "t" "2026-01-02T03:04Z")))
    (is (= 0 (mod (exact-timestamp-millisecond short) 60000)))))

(test impossible-timestamps-are-refused
  (flet ((refused-p (value)
           (equal "SESSION_QUERY_INVALID_WINDOW" (code-of (lambda () (parse-iso-timestamp "t" value))))))
    (is (refused-p "2026-13-01T00:00:00Z"))
    (is (refused-p "2026-02-30T00:00:00Z"))
    (is (refused-p "2026-01-01T24:00:00Z"))
    (is (refused-p "2026-01-01T00:60:00Z"))
    ;; A missing zone, a bad shape, and a non-string are refused too.
    (is (refused-p "2026-01-01T00:00:00"))
    (is (refused-p "yesterday"))
    (is (equal "SESSION_QUERY_INVALID_WINDOW"
               (code-of (lambda () (parse-iso-timestamp "t" 42)))))))

(test timestamps-compare-exactly-below-a-millisecond
  ;; The exact values, without going through the parser.
  (is (= 0 (compare-timestamps (list :millisecond 100 :remainder "")
                               (list :millisecond 100 :remainder ""))))
  (is (= 0 (compare-timestamps (list :millisecond 100 :remainder "1")
                               (list :millisecond 100 :remainder "10"))))
  (is (= -1 (compare-timestamps (list :millisecond 100 :remainder "")
                                (list :millisecond 100 :remainder "1"))))
  (is (= 1 (compare-timestamps (list :millisecond 100 :remainder "1")
                               (list :millisecond 100 :remainder ""))))
  (is (= -1 (compare-timestamps (list :millisecond 99 :remainder "9")
                                (list :millisecond 100 :remainder "")))))

(test the-bounds-widen-a-sub-millisecond-timestamp
  ;; A whole millisecond is its own bound on both sides.
  (let ((timestamp (parse-iso-timestamp "t" "2026-01-01T00:00:00.100Z")))
    (is (= (timestamp-lower-bound timestamp) (timestamp-upper-bound timestamp))))
  ;; A finer one widens: the lower bound is above, the upper bound just below the next ms.
  (let ((timestamp (parse-iso-timestamp "t" "2026-01-01T00:00:00.100001Z")))
    (is (> (timestamp-lower-bound timestamp)
           (coerce (exact-timestamp-millisecond timestamp) 'double-float)))
    (is (< (timestamp-upper-bound timestamp)
           (coerce (1+ (exact-timestamp-millisecond timestamp)) 'double-float)))
    (is (< (timestamp-lower-bound timestamp) (timestamp-upper-bound timestamp)))))

;;; ---------------------------------------------------------------------------
;;; Ranges
;;;

(test a-sequence-range-refuses-negatives-and-inversions
  (is (equal '(:from 2 :to 5) (sequence-range 2 5)))
  (is (null (sequence-range nil nil)))
  (dolist (bad (list (list -1 nil) (list nil -2) (list 5 2) (list 1.5 nil)))
    (is (equal "SESSION_QUERY_INVALID_WINDOW"
               (code-of (lambda () (apply #'sequence-range bad)))))))

(test a-time-range-uses-the-exact-bounds
  (let ((range (timestamp-range "created_at" "2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z")))
    (is (getf range :from))
    (is (getf range :to))
    (is (< (getf range :from) (getf range :to))))
  ;; An inverted range is refused, and an unstated one answers NIL.
  (is (equal "SESSION_QUERY_INVALID_WINDOW"
             (code-of (lambda () (timestamp-range "created_at"
                                                  "2026-01-02T00:00:00Z"
                                                  "2026-01-01T00:00:00Z")))))
  (is (null (timestamp-range "created_at" nil nil))))

(eikonal.harness.util.test-support:define-test-runner run-tests tool-session-query-suite "Harness tool-session-query input Common Lisp port")
