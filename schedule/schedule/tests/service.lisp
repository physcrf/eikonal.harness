;;;; service.lisp --- request bounds, list ordering, and task binding

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(test a-history-limit-is-bounded
  (is (equal (list :id "s" :limit 100)
             (validate-history-request (list :id "s" :limit 100))))
  (is (equal (list :id "s" :limit 1)
             (validate-history-request (list :id "s" :limit 1))))
  (dolist (limit '(0 101 2.5 nil))
    (let ((code (handler-case
                    (progn (validate-history-request (list :id "s" :limit limit)) nil)
                  (schedule-input-error (condition)
                    (schedule-input-error-code condition)))))
      (is (eq :invalid-rule code)))))

(test the-list-is-ordered-by-target-then-id
  (let ((views (list (list :id "b" :scheduled-at "2024-01-02T04:00:00.000Z")
                     (list :id "a" :scheduled-at "2024-01-02T03:00:00.000Z")
                     (list :id "c" :scheduled-at "2024-01-02T03:00:00.000Z"))))
    (is (equal '("a" "c" "b")
               (mapcar (lambda (view) (getf view :id)) (list-order views))))
    ;; The input is not reordered in place.
    (is (equal '("b" "a" "c") (mapcar (lambda (view) (getf view :id)) views)))))

(test a-history-answer-depends-on-the-session-binding
  (let* ((task (list :session-id "session-1"
                     :record (list :id "schedule-1" :kind :at :title "t" :prompt "p"
                                   :scheduled-at "2024-01-02T03:00:00.000Z")))
         (retention (list :days 7 :records 100)))
    ;; A task of another session is not found, not a page.
    (is (eq :schedule-not-found
            (getf (history-result (list :id "schedule-1" :session-id "session-2" :limit 10)
                                  task retention)
                  :code)))
    ;; An absent task is not found.
    (is (eq :schedule-not-found
            (getf (history-result (list :id "schedule-1" :session-id "session-1" :limit 10)
                                  nil retention)
                  :code)))
    ;; The right session gets a page.
    (let ((page (history-result (list :id "schedule-1" :session-id "session-1" :limit 10)
                                task retention)))
      (is (equal "schedule-1" (getf page :id)))
      (is (vectorp (getf page :records))))))

(test ownership-is-the-session-binding
  (is (owned-task-p (list :session-id "session-1") "session-1"))
  (is (not (owned-task-p (list :session-id "session-1") "session-2")))
  (is (not (owned-task-p nil "session-1"))))
