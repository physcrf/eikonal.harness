;;;; driver.lisp --- the timer pass and its loop

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun driver-task (id target &key (status :active))
  "One active task whose committed target is TARGET (an ISO instant)."
  (list :status status
        :record (list :id id :kind :once :scheduled-at target)))

(test a-pass-delivers-the-due-tasks-and-reports-the-next-delay
  (let* ((tasks (list (driver-task "a" "2026-01-01T00:00:00Z")
                      (driver-task "b" "2026-01-01T00:00:05Z")))
         (delivered '())
         (driver (make-schedule-driver
                  :tasks (lambda () tasks)
                  :now (lambda () (parse-offset-instant "2026-01-01T00:00:00Z"))
                  :deliver (lambda (due)
                             (setf delivered (mapcar (lambda (task) (getf (getf task :record) :id))
                                                     due))
                             '()))))
    (let ((outcome (schedule-driver-pass driver)))
      (is (equal '("a") delivered))
      (is (= 1 (getf outcome :due)))
      ;; The next delay is the gap to the second task, capped by the timer's maximum.
      (is (<= 0 (getf outcome :delay)))
      (is (<= (getf outcome :delay) +max-timer-delay-ms+)))))

(test a-failed-delivery-is-not-re-armed
  (let* ((tasks (list (driver-task "a" "2026-01-01T00:00:00Z")))
         (driver (make-schedule-driver
                  :tasks (lambda () tasks)
                  :now (lambda () (parse-offset-instant "2026-01-01T00:00:00Z"))
                  :deliver (lambda (due)
                             (declare (ignore due))
                             '("a")))))
    (let ((outcome (schedule-driver-pass driver)))
      ;; The task is still due, but the failed id is excluded from the next target, so
      ;; there is nothing left to wait for in this pass.
      (is (equal '("a") (getf outcome :failed)))
      (is (null (getf outcome :delay))))))

(test the-loop-runs-passes-until-nothing-is-scheduled
  (let* ((instant (parse-offset-instant "2026-01-01T00:00:00Z"))
         (now instant)
         (tasks (list (driver-task "a" "2026-01-01T00:00:00Z")
                      (driver-task "b" "2026-01-01T00:00:10Z")))
         (delivered '())
         (sleeps '())
         (driver (make-schedule-driver
                  :tasks (lambda ()
                           (remove-if (lambda (task)
                                        (member (getf (getf task :record) :id) delivered
                                                :test #'equal))
                                      tasks))
                  :now (lambda () now)
                  :deliver (lambda (due)
                             (dolist (task due)
                               (push (getf (getf task :record) :id) delivered))
                             '())
                  :sleep (lambda (ms) (push ms sleeps) (incf now ms)))))
    (schedule-driver-loop driver)
    (is (equal '("b" "a") delivered))
    ;; The delay is capped by the timer's maximum, so a far target may take several
    ;; passes of the cap; what matters is that the loop advanced and delivered both.
    ;; A zero delay is a pass that delivered something and immediately re-read the
    ;; snapshot; every delay is a real number of milliseconds, never negative.
    (is (>= (length sleeps) 1))
    (is (every (lambda (ms) (>= ms 0)) sleeps))))

(test the-loop-stops-when-nothing-is-scheduled
  (let ((driver (make-schedule-driver
                 :tasks (lambda () '())
                 :now (lambda () 0))))
    (let ((outcome (schedule-driver-loop driver)))
      (is (null (getf outcome :delay)))
      (is (zerop (getf outcome :due)))
      (is (= 1 (schedule-driver-passes driver))))))

(test the-loop-stops-when-disposed
  (let ((driver (make-schedule-driver
                 :tasks (lambda () (list (driver-task "a" "2030-01-01T00:00:00Z")))
                 :now (lambda () 0)
                 :sleep (lambda (ms) (declare (ignore ms)) nil))))
    (schedule-driver-dispose driver)
    (is (null (schedule-driver-loop driver)))
    (is (zerop (schedule-driver-passes driver)))))
