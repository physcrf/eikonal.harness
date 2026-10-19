;;;; wall.lisp --- the daily and weekly rules in a fixed-offset zone

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun daily-record (&key (time "03:04:05.000") (zone "UTC")
                          (at "2024-01-02T03:04:05.000Z"))
  (list :time time :time-zone zone :scheduled-at at))

(test a-daily-rule-fires-once-a-local-day
  ;; 2024-01-02T03:04:05Z is the target; a decision later that day still measures
  ;; from the same local occurrence.
  (let ((result (resolve-daily-occurrence (daily-record) 1704165000000)))
    (is (equal "2024-01-02T03:04:05.000Z" (getf result :occurrence-at)))
    (is (equal "2024-01-03T03:04:05.000Z" (getf result :next-scheduled-at))))
  ;; A decision before the day's time still cannot go behind the committed target:
  ;; the target itself is the due occurrence.
  (let ((result (resolve-daily-occurrence (daily-record) 1704164700000)))
    (is (equal "2024-01-02T03:04:05.000Z" (getf result :occurrence-at)))
    (is (equal "2024-01-03T03:04:05.000Z" (getf result :next-scheduled-at)))))

(test a-daily-rule-uses-its-zone
  ;; The same rule in +08:00 fires eight hours earlier in UTC terms: 03:04:05 local
  ;; is 2024-01-01T19:04:05Z.
  (let ((result (resolve-daily-occurrence
                 (daily-record :zone "+08:00" :at "2024-01-01T19:04:05.000Z")
                 1704165000000)))
    (is (equal "2024-01-01T19:04:05.000Z" (getf result :occurrence-at)))
    (is (equal "2024-01-02T19:04:05.000Z" (getf result :next-scheduled-at)))))

(test a-daily-rule-refuses-what-it-cannot-resolve
  ;; A decision before the committed target.
  (is (search "cannot precede"
              (handler-case
                  (progn (resolve-daily-occurrence (daily-record) 1704164600000) "")
                (schedule-log-error (condition) (schedule-log-error-message condition)))))
  ;; An IANA zone would need the database.
  (is (search "IANA database"
              (handler-case
                  (progn (resolve-daily-occurrence (daily-record :zone "Europe/Berlin")
                                                   1704165000000)
                         "")
                (schedule-input-error (condition)
                  (schedule-input-error-message condition))))))

(defun weekly-record (&key (weekdays '(2)) (time "03:04:05.000") (zone "UTC")
                            (at "2024-01-02T03:04:05.000Z"))
  (list :time time :time-zone zone :weekdays weekdays :scheduled-at at))

(test a-weekly-rule-fires-on-its-selected-weekday
  ;; 2024-01-02 is a Tuesday (ISO 2).  A decision that day sees Tuesday's
  ;; occurrence and the next Tuesday as the future target.
  (let ((result (resolve-weekly-occurrence (weekly-record) 1704165000000)))
    (is (equal "2024-01-02T03:04:05.000Z" (getf result :occurrence-at)))
    (is (equal "2024-01-09T03:04:05.000Z" (getf result :next-scheduled-at))))
  ;; Asked on a Monday, the latest occurrence is the previous Tuesday and the
  ;; next is tomorrow.
  (let ((result (resolve-weekly-occurrence (weekly-record) 1704600000000)))
    (is (equal "2024-01-02T03:04:05.000Z" (getf result :occurrence-at)))
    (is (equal "2024-01-09T03:04:05.000Z" (getf result :next-scheduled-at)))))

(test a-weekly-rule-honours-every-selected-day
  ;; Monday and Friday (ISO 1 and 5): from a Wednesday the latest is Monday and
  ;; the next is Friday.
  (let* ((record (weekly-record :weekdays '(1 5)))
         (result (resolve-weekly-occurrence record 1704816000000)))
    (is (equal "2024-01-08T03:04:05.000Z" (getf result :occurrence-at)))
    (is (equal "2024-01-12T03:04:05.000Z" (getf result :next-scheduled-at)))))
