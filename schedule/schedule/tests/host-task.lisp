;;;; host-task.lisp --- one host task and the in-memory store

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun task-now ()
  (epoch-of "2026-10-30T00:00:00.000Z"))

(defun sample-task (&rest overrides)
  (apply #'make-host-task
         (append overrides
                 (list :id "task-1"
                       :title "Daily check"
                       :prompt "Check the queue"
                       :timing (list :kind :rrule
                                     :rrule (format nil "DTSTART:20261101T090000Z~%RRULE:FREQ=DAILY"))
                       :target :this-session
                       :now (task-now)))))

(test a-host-task-is-stored-with-its-first-target
  (let ((task (sample-task)))
    (is (equal "task-1" (getf task :id)))
    (is (equal "Daily check" (getf task :title)))
    (is (eq :this-session (getf task :target)))
    (is (eq :active (getf task :status)))
    (is (equal "2026-11-01T09:00:00.000Z" (getf task :scheduled-at)))
    (is (eql 0 (host-task-revision task)))
    (is (host-task-active-p task))))

(test a-host-task-refuses-missing-fields
  (flet ((code-of (&rest overrides)
           (handler-case (progn (apply #'sample-task overrides) nil)
             (schedule-input-error (condition) (schedule-input-error-code condition)))))
    (is (eq :invalid-prompt (code-of :title "  ")))
    (is (eq :invalid-prompt (code-of :prompt "")))
    (is (eq :invalid-rule (code-of :target :somewhere)))
    (is (eq :invalid-rule (code-of :timing (list :kind :later))))))

(test editing-a-task-bumps-its-revision
  (let* ((task (sample-task))
         (edited (edit-host-task task :title "Renamed" :now (+ (task-now) 60000))))
    (is (equal "Renamed" (getf edited :title)))
    (is (eql 1 (host-task-revision edited)))
    (is (equal "2026-11-01T09:00:00.000Z" (getf edited :scheduled-at)))
    ;; The original is untouched.
    (is (eql 0 (host-task-revision task)))))

(test a-stale-revision-is-a-conflict
  (let* ((task (sample-task))
         (edited (edit-host-task task :title "New" :now (task-now))))
    (is (eq :schedule-conflict
            (handler-case
                (progn (edit-host-task edited :title "Newer"
                                       :expected-revision 0 :now (task-now))
                       nil)
              (schedule-input-error (condition) (schedule-input-error-code condition)))))))

(test pausing-and-resuming-keeps-the-target
  (let* ((task (sample-task))
         (paused (edit-host-task task :status :paused :now (task-now)))
         (resumed (edit-host-task paused :status :active :now (task-now))))
    (is (eq :paused (getf paused :status)))
    (is (eq :active (getf resumed :status)))
    (is (equal (getf task :scheduled-at) (getf resumed :scheduled-at)))
    (is (eql 2 (host-task-revision resumed)))))

(test a-timing-change-recomputes-the-target
  (let* ((task (sample-task))
         (edited (edit-host-task task
                                 :timing (list :kind :after :after-seconds 60)
                                 :now (task-now))))
    (is (eq :after (getf (getf edited :timing) :kind)))
    (is (equal "2026-10-30T00:01:00.000Z" (getf edited :scheduled-at)))))

(test the-memory-store-keeps-insertion-order-and-replaces-in-place
  (let ((store (make-memory-schedule-store)))
    (schedule-store-put store (sample-task :id "a" :title "A"))
    (schedule-store-put store (sample-task :id "b" :title "B"))
    (schedule-store-put store (sample-task :id "a" :title "A2"))
    (is (equal '("a" "b") (mapcar (lambda (task) (getf task :id))
                                  (schedule-store-list store))))
    (is (equal "A2" (getf (schedule-store-get store "a") :title)))
    (is (null (schedule-store-get store "missing")))
    (is (schedule-store-delete store "a"))
    (is (not (schedule-store-delete store "a")))
    (is (equal '("b") (mapcar (lambda (task) (getf task :id))
                              (schedule-store-list store))))))
