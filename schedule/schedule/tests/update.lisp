;;;; update.lisp --- name, instruction, and timing updates

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun every-task (&key (seconds 60) (at "2024-01-02T03:05:05.000Z"))
  (list :id "schedule-1" :kind :every :title "Remind" :prompt "water"
        :every-seconds seconds :scheduled-at at))

(test a-content-only-update-keeps-the-committed-target
  (let* ((current (every-task))
         (result (resolve-schedule-update current current nil 1704165000000
                                          (list :title "Drink" :prompt "drink water"))))
    (is (getf result :updated))
    (is (equal "Drink" (getf (getf result :record) :title)))
    (is (equal "drink water" (getf (getf result :record) :prompt)))
    ;; The target is untouched by a name change.
    (is (equal "2024-01-02T03:05:05.000Z" (getf (getf result :record) :scheduled-at))))
  ;; The same content answers the same record, so nothing is written.
  (let* ((current (every-task))
         (result (resolve-schedule-update current current nil 1704165000000
                                          (list :title "Remind"))))
    (is (null (getf result :updated)))
    (is (eq current (getf result :record)))))

(test an-equivalent-timing-change-keeps-the-target
  ;; Same interval: the committed target stays.
  (let* ((current (every-task))
         (result (resolve-schedule-update current current
                                          (list :kind :every :every-seconds 60)
                                          1704165000000)))
    (is (null (getf result :updated))))
  ;; A new interval re-anchors the target from now.
  (let* ((current (every-task))
         (result (resolve-schedule-update current current
                                          (list :kind :every :every-seconds 120)
                                          1704165000000)))
    (is (getf result :updated))
    ;; Now is 03:10:00Z, so two minutes later is the first new target.
    (is (equal "2024-01-02T03:12:00.000Z" (getf (getf result :record) :scheduled-at)))
    (is (= 120 (getf (getf result :record) :every-seconds)))))

(test a-different-kind-replaces-the-rule
  (let* ((current (every-task))
         (result (resolve-schedule-update
                  current current
                  (list :kind :at :at "2024-01-02T04:00:00.000Z")
                  1704165000000)))
    (is (eq :at (getf (getf result :record) :kind)))
    (is (equal "2024-01-02T04:00:00.000Z" (getf (getf result :record) :scheduled-at))))
  ;; A daily rule starts at the next local time.
  (let* ((current (every-task))
         (result (resolve-schedule-update
                  current current
                  (list :kind :daily :daily (list :time "05:00:00" :time-zone "UTC"))
                  1704165000000)))
    (is (eq :daily (getf (getf result :record) :kind)))
    (is (equal "05:00:00.000" (getf (getf result :record) :time)))
    ;; 03:10 UTC is before 05:00 the same day, so that day's 05:00 is the first target.
    (is (equal "2024-01-02T05:00:00.000Z" (getf (getf result :record) :scheduled-at)))))

(test a-stale-expectation-is-a-conflict
  (let* ((current (every-task))
         (stale (list :id "schedule-1" :kind :every :title "Remind" :prompt "tea"
                      :every-seconds 60 :scheduled-at "2024-01-02T03:05:05.000Z"))
         (result (resolve-schedule-update current stale nil 1704165000000)))
    (is (null (getf result :updated)))
    (is (eq :schedule-conflict (getf result :code)))))

(test an-invalid-update-is-refused-with-its-code
  ;; A blank prompt.
  (let* ((current (every-task))
         (result (resolve-schedule-update current current nil 1704165000000
                                          (list :prompt "   "))))
    (is (eq :invalid-prompt (getf result :code))))
  ;; A malformed timing change (the selector does not match the kind).
  (let* ((current (every-task))
         (result (resolve-schedule-update current current
                                          (list :kind :every :every-seconds 60 :at "x")
                                          1704165000000)))
    (is (eq :invalid-rule (getf result :code))))
  ;; An interval below the floor.
  (let* ((current (every-task))
         (result (resolve-schedule-update current current
                                          (list :kind :every :every-seconds 10)
                                          1704165000000)))
    (is (eq :frequency-too-high (getf result :code)))))
