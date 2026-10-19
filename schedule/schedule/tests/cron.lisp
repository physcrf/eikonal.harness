;;;; cron.lisp --- the five-field dialect

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun minute-spec () (aref +cron-fields+ 0))
(defun dow-spec () (aref +cron-fields+ 4))

(test a-star-expands-to-the-whole-field
  (let ((field (parse-cron-field "*" (minute-spec))))
    (is (= 60 (length (getf field :values))))
    (is (= 0 (aref (getf field :values) 0)))
    (is (= 59 (aref (getf field :values) 59)))
    (is (getf field :star))
    (is (equal "0-59" (getf field :canonical)))))

(test a-step-and-a-range-expand-to-their-values
  (let ((field (parse-cron-field "*/15" (minute-spec))))
    (is (equal '(0 15 30 45) (coerce (getf field :values) 'list)))
    (is (equal "0-45/15" (getf field :canonical))))
  (let ((field (parse-cron-field "10-20/5" (minute-spec))))
    (is (equal '(10 15 20) (coerce (getf field :values) 'list))))
  ;; A plain value and a list are the same value set.
  (is (equal '(0 30) (coerce (getf (parse-cron-field "0,30" (minute-spec)) :values) 'list)))
  ;; A uniform two-value set spells as a stepped range, as the encoder does.
  (is (equal "0-30/30" (getf (parse-cron-field "0,30" (minute-spec)) :canonical)))
  ;; A single value keeps its bare spelling.
  (is (equal "5" (getf (parse-cron-field "5" (minute-spec)) :canonical))))

(test sunday-folds-seven-onto-zero
  (is (equal '(0) (coerce (getf (parse-cron-field "7" (dow-spec)) :values) 'list)))
  (is (equal '(0 1) (coerce (getf (parse-cron-field "0,1,7" (dow-spec)) :values) 'list))))

(test malformed-fields-are-refused
  ;; Out of range.
  (is (eq :invalid-rule
          (handler-case (progn (parse-cron-field "60" (minute-spec)) nil)
            (schedule-input-error (condition) (schedule-input-error-code condition)))))
  ;; Inverted range.
  (is (eq :invalid-rule
          (handler-case (progn (parse-cron-field "20-10" (minute-spec)) nil)
            (schedule-input-error (condition) (schedule-input-error-code condition)))))
  ;; Empty list element.
  (is (eq :invalid-rule
          (handler-case (progn (parse-cron-field "1,,2" (minute-spec)) nil)
            (schedule-input-error (condition) (schedule-input-error-code condition)))))
  ;; A non-positive step and a bare step without a range.
  (is (eq :invalid-rule
          (handler-case (progn (parse-cron-field "*/0" (minute-spec)) nil)
            (schedule-input-error (condition) (schedule-input-error-code condition)))))
  (is (eq :invalid-rule
          (handler-case (progn (parse-cron-field "5/2" (minute-spec)) nil)
            (schedule-input-error (condition) (schedule-input-error-code condition))))))

(test an-expression-needs-five-fields
  ;; A star canonicalizes to the range it covers, which is the same value set.
  (let ((parsed (parse-cron-expression "0 3 * * 1-5")))
    (is (equal "0 3 1-31 1-12 1-5" (getf parsed :canonical)))
    (is (= 5 (length (getf parsed :fields)))))
  ;; A canonical expression is stable under a second parse.
  (let* ((first (parse-cron-expression "*/15 0-6 1,15 * 0"))
         (second (parse-cron-expression (getf first :canonical))))
    (is (equal (getf first :canonical) (getf second :canonical))))
  ;; Four fields and six fields are both refused.
  (dolist (expression '("* * * *" "* * * * * *"))
    (is (eq :invalid-rule
            (handler-case (progn (parse-cron-expression expression) nil)
              (schedule-input-error (condition) (schedule-input-error-code condition)))))))

;;; ---------------------------------------------------------------------------
;;; The date search
;;;

(defun cron-record (&key (expression "0 3 * * *") (zone "UTC")
                         (at "2024-01-02T03:00:00.000Z"))
  (list :expression expression :time-zone zone :scheduled-at at))

(test a-cron-rule-fires-at-its-local-minute
  ;; The target is 2024-01-02T03:00Z; a decision later that day keeps it, and the
  ;; next occurrence is the following midnight-three.
  (let ((result (resolve-cron-occurrence (cron-record) 1704165000000)))
    (is (equal "2024-01-02T03:00:00.000Z" (getf result :occurrence-at)))
    (is (equal "2024-01-03T03:00:00.000Z" (getf result :next-scheduled-at)))))

(test a-weekday-cron-rule-skips-other-days
  ;; Mondays at 03:00.  2024-01-01 is a Monday, so from a Tuesday the latest is
  ;; that Monday and the next is the following Monday.
  (let ((result (resolve-cron-occurrence
                 (cron-record :expression "0 3 * * 1"
                              :at "2024-01-01T03:00:00.000Z")
                 1704165000000)))
    (is (equal "2024-01-01T03:00:00.000Z" (getf result :occurrence-at)))
    (is (equal "2024-01-08T03:00:00.000Z" (getf result :next-scheduled-at)))))

(test vixie-day-semantics-pick-the-right-branch
  ;; Both restricted: either field suffices.  "0 3 1 * 5" fires on the 1st or on
  ;; Fridays, so from 2024-01-03 (Wednesday) the next is Friday the 5th.
  (let ((result (resolve-cron-occurrence
                 (cron-record :expression "0 3 1 * 5"
                              :at "2024-01-01T03:00:00.000Z")
                 1704300000000)))
    (is (equal "2024-01-05T03:00:00.000Z" (getf result :next-scheduled-at))))
  ;; One side starred: both must match.  "0 3 * * 5" is Fridays only.
  (let ((result (resolve-cron-occurrence
                 (cron-record :expression "0 3 * * 5"
                              :at "2024-01-01T03:00:00.000Z")
                 1704300000000)))
    (is (equal "2024-01-05T03:00:00.000Z" (getf result :next-scheduled-at)))
    ;; With day-of-month starred too, the 1st alone does not fire.
    (let ((first (resolve-cron-occurrence
                  (cron-record :expression "0 3 * * 5"
                               :at "2024-02-01T03:00:00.000Z")
                  1706760000000)))
      (is (equal "2024-02-02T03:00:00.000Z" (getf first :next-scheduled-at))))))

(test a-cron-rule-honours-its-zone
  ;; 03:00 in +08:00 is 2024-01-01T19:00Z.
  (let ((result (resolve-cron-occurrence
                 (cron-record :zone "+08:00" :at "2024-01-01T19:00:00.000Z")
                 1704165000000)))
    (is (equal "2024-01-01T19:00:00.000Z" (getf result :occurrence-at)))
    (is (equal "2024-01-02T19:00:00.000Z" (getf result :next-scheduled-at)))))

(test a-cron-rule-refuses-a-decision-before-its-target
  (is (search "cannot precede"
              (handler-case
                  (progn (resolve-cron-occurrence (cron-record) 1704100000000) "")
                (schedule-log-error (condition) (schedule-log-error-message condition))))))
