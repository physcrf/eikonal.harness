;;;; runtime.lisp --- one dispatch pass's decisions

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun task (&key (id "schedule-1") (session "session-1") (kind :every)
                     (at "2024-01-02T03:05:05.000Z") (seconds 60)
                     (status :active) (prompt "water"))
  (list :session-id session
        :status status
        :record (case kind
                  (:every (list :id id :kind :every :title "t" :prompt prompt
                                :every-seconds seconds :scheduled-at at))
                  (t (list :id id :kind :at :title "t" :prompt prompt
                           :scheduled-at at)))))

(test due-tasks-are-the-active-past-targets
  (let ((tasks (list (task :id "a" :at "2024-01-02T03:05:05.000Z")
                     (task :id "b" :at "2024-01-02T03:10:00.000Z")
                     (task :id "c" :at "2024-01-02T03:00:00.000Z" :status :inactive))))
    ;; At 03:06, only a is due (c is inactive; b is in the future).
    (is (equal '("a") (mapcar (lambda (item) (getf (getf item :record) :id))
                               (due-tasks tasks 1704164760000))))
    ;; At 03:10, a and b are due.
    (is (equal '("a" "b") (mapcar (lambda (item) (getf (getf item :record) :id))
                                   (due-tasks tasks 1704165000000))))))

(test a-recurring-group-is-one-session-and-a-one-shot-is-alone
  (let* ((first (task :id "a"))
         (second (task :id "b"))
         (other (task :id "c" :session "session-2"))
         (one-shot (task :id "d" :kind :at))
         (due (list first second other one-shot)))
    ;; A recurring task batches its own session's recurring tasks only.
    (is (equal '("a" "b")
               (mapcar (lambda (item) (getf (getf item :record) :id))
                       (delivery-group due first))))
    ;; A one-shot is delivered alone.
    (is (equal '("d") (mapcar (lambda (item) (getf (getf item :record) :id))
                               (delivery-group due one-shot))))))

(test a-clock-rollback-unadmits-a-future-member
  (let ((group (list (task :id "a" :at "2024-01-02T03:05:05.000Z")
                     (task :id "b" :at "2024-01-02T04:00:00.000Z"))))
    (is (equal '("a") (mapcar (lambda (item) (getf (getf item :record) :id))
                               (admitted-tasks group 1704164760000))))))

(test a-one-shot-commit-becomes-inactive
  (let* ((one-shot (task :id "a" :kind :at))
         (plans (plan-deliveries (list one-shot) 1704164760000 "m1"
                                 "2024-01-02T03:06:00.000Z"))
         (plan (first plans)))
    (is (eq :inactive (getf plan :status)))
    ;; The receipt is appended to the history with this message id.
    (is (equal "m1" (getf (getf plan :last-delivery) :message-id)))
    (is (equal "water" (getf (aref (getf (getf plan :delivery-history) :records) 0) :prompt)))))

(test a-recurring-commit-moves-to-its-next-occurrence
  (let* ((recurring (task :id "a" :at "2024-01-02T03:05:05.000Z"))
         (plans (plan-deliveries (list recurring) 1704164760000 "m1"
                                 "2024-01-02T03:06:00.000Z"))
         (plan (first plans)))
    (is (eq :active (getf plan :status)))
    (is (equal "2024-01-02T03:06:05.000Z" (getf (getf plan :record) :scheduled-at)))
    (is (equal "2024-01-02T03:05:05.000Z"
               (getf (getf plan :last-delivery) :scheduled-at)))))

(test the-next-timer-is-the-shortest-remaining-target
  ;; 30 seconds from now to the nearest target.
  (let ((tasks (list (task :id "a" :at "2024-01-02T03:05:35.000Z")
                     (task :id "b" :at "2024-01-02T03:10:00.000Z"))))
    (is (= 30000 (next-timer-delay tasks '() 1704164705000))))
  ;; Nothing active: no timer.
  (is (null (next-timer-delay (list (task :id "a" :status :inactive)) '()
                              1704164705000)))
  ;; A failed task is not re-armed.
  (let ((tasks (list (task :id "a" :at "2024-01-02T03:05:35.000Z")
                     (task :id "b" :at "2024-01-02T03:10:00.000Z"))))
    (is (= 295000 (next-timer-delay tasks '("a") 1704164705000)))))
