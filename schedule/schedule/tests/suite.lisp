;;;; suite.lisp --- Schedule input validation

(in-package #:eikonal.harness.schedule.schedule/tests)

(def-suite schedule-suite :description "Schedule input validation.")

(in-suite schedule-suite)

(defmacro refusal (code &body body)
  "Assert BODY refuses with CODE, answering the condition."
  `(handler-case (progn ,@body (fail "expected a refusal"))
     (schedule-input-error (condition)
       (is (eq ,code (schedule-input-error-code condition)))
       condition)))

(test a-title-is-required-trimmed-and-bounded
  (is (equal "Deploy" (schedule-title "  Deploy  ")))
  (refusal :invalid-prompt (schedule-title ""))
  (refusal :invalid-prompt (schedule-title "   "))
  (refusal :invalid-prompt (schedule-title nil))
  (let ((condition (refusal :invalid-prompt
                     (schedule-title (make-string (1+ +max-title-length+) :initial-element #\a)))))
    (is (search (format nil "~a characters" +max-title-length+)
                (schedule-input-error-message condition))))
  ;; Exactly the maximum is accepted.
  (is (= +max-title-length+
         (length (schedule-title (make-string +max-title-length+ :initial-element #\a))))))

(test a-time-zone-is-utc-or-an-iana-shaped-name
  (is (equal "UTC" (canonicalize-time-zone "UTC")))
  (is (equal "Asia/Shanghai" (canonicalize-time-zone "Asia/Shanghai")))
  (is (equal "America/Argentina/Buenos_Aires"
             (canonicalize-time-zone "America/Argentina/Buenos_Aires")))
  ;; Not a selector: empty, padded, lowercase-only, or a bare word.
  (refusal :invalid-time-zone (canonicalize-time-zone ""))
  (refusal :invalid-time-zone (canonicalize-time-zone " UTC"))
  (refusal :invalid-time-zone (canonicalize-time-zone "Asia"))
  ;; A lowercase Area/Location is shape-valid; only a database can say whether it
  ;; exists, which is the documented gap.
  (is (equal "asia/shanghai" (canonicalize-time-zone "asia/shanghai"))))

(test an-explicit-offset-instant-is-epoch-milliseconds
  ;; 2024-01-02T03:04:05Z is 1704164645000.
  (is (= 1704164645000 (parse-offset-instant "2024-01-02T03:04:05Z")))
  (is (= 1704164645123 (parse-offset-instant "2024-01-02T03:04:05.123Z")))
  ;; The same instant written in +08:00 is eleven o'clock there.
  (is (= 1704164645000 (parse-offset-instant "2024-01-02T11:04:05+08:00")))
  ;; And in -05:00 it is the previous evening.
  (is (= 1704164645000 (parse-offset-instant "2024-01-01T22:04:05-05:00")))
  ;; An hour's difference is an hour of epoch: 04:04:05Z is one hour later.
  (is (= (+ 1704164645000 3600000) (parse-offset-instant "2024-01-02T04:04:05Z")))
  ;; No offset, a bad offset, and a negative zero offset are refused.
  (refusal :invalid-rule (parse-offset-instant "2024-01-02T03:04:05"))
  (refusal :invalid-rule (parse-offset-instant "2024-01-02T03:04:05+24:00"))
  (refusal :invalid-rule (parse-offset-instant "2024-01-02T03:04:05-00:00"))
  (refusal :invalid-rule (parse-offset-instant nil)))

(test a-local-at-needs-a-fixed-offset-zone
  ;; A local wall-clock time in +08:00 names the same instant as 03:04:05Z.
  (is (= 1704164645000
         (parse-at-input (list :date "2024-01-02" :time "11:04:05"
                               :time-zone "+08:00"))))
  (is (= 1704164645000
         (parse-at-input (list :date "2024-01-02" :time "03:04:05"
                               :time-zone "UTC"))))
  ;; An IANA zone is refused here, with the reason, because resolving it needs a
  ;; database this port does not carry.
  (let ((condition (refusal :invalid-time-zone
                     (parse-at-input (list :date "2024-01-02" :time "03:04:05"
                                           :time-zone "Europe/Berlin")))))
    (is (search "IANA database" (schedule-input-error-message condition))))
  ;; A missing member and a non-string zone are refused distinctly.
  (refusal :invalid-rule (parse-at-input (list :date "2024-01-02" :time "03:04:05")))
  (refusal :invalid-time-zone (parse-at-input (list :date "2024-01-02" :time "03:04:05"
                                                    :time-zone 8)))
  (refusal :invalid-rule (parse-at-input 42)))

(test an-instant-round-trips-through-its-stored-form
  (let ((text (format-offset-instant 1704164645123)))
    (is (equal "2024-01-02T03:04:05.123Z" text))
    (is (= 1704164645123 (parse-offset-instant text)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'schedule-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness schedule Common Lisp port~%"
            passed)
    (unless passed
      (error "The Schedule test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; The fixed-rate rule
;;;

(test a-fixed-rate-occurrence-is-the-latest-due-step
  ;; A minute past the target is the target itself; two minutes in is the second step.
  (let ((record (list :scheduled-at "2024-01-02T03:04:05.000Z" :every-seconds 60)))
    ;; 1704164765000 is two minutes after the target: the second step is due.
    (is (equal "2024-01-02T03:06:05.000Z"
               (getf (resolve-every-occurrence record 1704164765000) :occurrence-at)))
    (is (equal "2024-01-02T03:07:05.000Z"
               (getf (resolve-every-occurrence record 1704164765000) :next-scheduled-at)))
    ;; One second past the target: the target itself is the latest due occurrence.
    (is (equal "2024-01-02T03:04:05.000Z"
               (getf (resolve-every-occurrence record 1704164646000) :occurrence-at)))
    ;; Two and a half intervals in: the occurrence is two steps, the next is three.
    (let ((result (resolve-every-occurrence record (+ 1704164645000 (* 150 1000)))))
      (is (equal "2024-01-02T03:06:05.000Z" (getf result :occurrence-at)))
      (is (equal "2024-01-02T03:07:05.000Z" (getf result :next-scheduled-at))))))

(test a-fixed-rate-rule-refuses-what-it-cannot-resolve
  (let ((record (list :scheduled-at "2024-01-02T03:04:05.000Z" :every-seconds 60)))
    ;; A decision before the committed target.
    (let ((message (handler-case
                       (progn (resolve-every-occurrence record 1704164600000) "")
                     (schedule-log-error (condition)
                       (schedule-log-error-message condition)))))
      (is (search "cannot precede" message)))
    ;; A decision outside the four-digit-year range.
    (let ((caught nil))
      (handler-case (resolve-every-occurrence record 0)
        (schedule-log-error () (setf caught t)))
      (is (not (null caught))))
    ;; A non-positive interval.
    (let ((caught nil))
      (handler-case (resolve-every-occurrence
                     (list :scheduled-at "2024-01-02T03:04:05.000Z" :every-seconds 0)
                     1704164765000)
        (schedule-log-error () (setf caught t)))
      (is (not (null caught))))))

(test an-every-interval-has-a-fixed-lower-bound
  (is (= 60 (validate-every-seconds 60)))
  (is (= 3600 (validate-every-seconds 3600)))
  (let ((caught nil))
    (handler-case (validate-every-seconds 59)
      (schedule-input-error (condition)
        (setf caught (schedule-input-error-code condition))))
    (is (eq :frequency-too-high caught)))
  (let ((caught nil))
    (handler-case (validate-every-seconds 1.5)
      (schedule-input-error () (setf caught t)))
    (is (not (null caught)))))


;;; ---------------------------------------------------------------------------
;;; Record creation
;;;

(test a-relative-record-computes-its-target
  (let ((now 1704164645000))
    (let ((record (create-after-schedule-record "schedule-1" "  water  " 60 now "  Remind  ")))
      (is (equal "schedule-1" (getf record :id)))
      (is (eq :after (getf record :kind)))
      (is (equal "Remind" (getf record :title)))
      (is (equal "water" (getf record :prompt)))
      (is (= 60 (getf record :after-seconds)))
      (is (equal "2024-01-02T03:05:05.000Z" (getf record :scheduled-at))))
    ;; A zero or fractional delay is refused.
    (is (eq :invalid-rule
            (handler-case (progn (create-after-schedule-record "a" "x" 0 now "t") nil)
              (schedule-input-error (condition) (schedule-input-error-code condition)))))
    ;; A blank prompt is refused before the target matters.
    (is (eq :invalid-prompt
            (handler-case (progn (create-after-schedule-record "a" "   " 60 now "t") nil)
              (schedule-input-error (condition) (schedule-input-error-code condition)))))))

(test an-absolute-record-resolves-its-selector
  (let* ((now 1704164645000)
         (record (create-at-schedule-record
                  "schedule-2" "check" "2024-01-02T03:04:06.000Z" now "Check")))
    (is (eq :at (getf record :kind)))
    (is (equal "2024-01-02T03:04:06.000Z" (getf record :scheduled-at))))
  ;; A local calendar value in a fixed offset resolves to the same instant.
  (is (equal "2024-01-02T03:04:06.000Z"
             (getf (create-at-schedule-record
                    "s" "p" (list :date "2024-01-02" :time "11:04:06"
                                  :time-zone "+08:00")
                    1704164645000 "t")
                   :scheduled-at))))

(test a-target-must-be-representable-and-in-the-future
  (let ((now 1704164645000))
    ;; A target equal to now is not future.
    (let ((code (handler-case
                    (progn (create-at-schedule-record "s" "p" "2024-01-02T03:04:05.000Z" now "t") nil)
                  (schedule-input-error (condition) (schedule-input-error-code condition)))))
      (is (eq :not-future code)))
    ;; A target before now is not future either.
    (let ((code (handler-case
                    (progn (create-at-schedule-record "s" "p" "2024-01-02T03:04:04.000Z" now "t") nil)
                  (schedule-input-error (condition) (schedule-input-error-code condition)))))
      (is (eq :not-future code)))
    ;; An unrepresentable instant is refused as out of range rather than not future.
    (let ((code (handler-case
                    (progn (future-instant 0 now) nil)
                  (schedule-input-error (condition) (schedule-input-error-code condition)))))
      (is (eq :time-out-of-range code)))))
