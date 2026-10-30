;;;; file-store.lisp --- the persisted host-task document

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun store-directory ()
  (let ((path (format nil "/tmp/dsh-schedule-store-~6,'0x/"
                      (random #x1000000))))
    (ensure-directories-exist path)
    path))

(defun store-task (&rest overrides)
  (apply #'make-host-task
         (append overrides
                 (list :id "schedule-1"
                       :title "Queue check"
                       :prompt "Check the queue"
                       :timing (list :kind :rrule
                                     :rrule (format nil "DTSTART:20300101T090000Z~%RRULE:FREQ=DAILY"))
                       :target :new-once
                       :now (epoch-of "2026-10-30T00:00:00.000Z")))))

(test a-file-store-round-trips-tasks-and-their-order
  (let* ((directory (store-directory))
         (store (make-file-schedule-store directory)))
    (schedule-store-put store (store-task :id "schedule-1"))
    (schedule-store-put store (store-task :id "schedule-2" :title "Second"))
    (let ((reopened (make-file-schedule-store directory)))
      (is (equal '("schedule-1" "schedule-2")
                 (mapcar (lambda (task) (getf task :id))
                         (schedule-store-list reopened))))
      (let ((task (schedule-store-get reopened "schedule-1")))
        (is (equal "Queue check" (getf task :title)))
        (is (eq :new-once (getf task :target)))
        (is (eq :active (getf task :status)))
        (is (eql 0 (getf task :revision)))
        (is (equal "2030-01-01T09:00:00.000Z" (getf task :scheduled-at)))
        (is (eq :rrule (getf (getf task :timing) :kind)))))))

(test a-file-store-persists-edits-and-deletes
  (let* ((directory (store-directory))
         (store (make-file-schedule-store directory)))
    (schedule-store-put store (store-task))
    (let ((edited (edit-host-task (schedule-store-get store "schedule-1")
                                  :title "Renamed"
                                  :timing (list :kind :after :after-seconds 60)
                                  :now (epoch-of "2026-10-30T00:00:00.000Z"))))
      (is (eql 1 (getf edited :revision)))
      (schedule-store-put store edited))
    (let ((reopened (make-file-schedule-store directory)))
      (is (equal "Renamed" (getf (schedule-store-get reopened "schedule-1") :title)))
      (is (eq :after (getf (getf (schedule-store-get reopened "schedule-1") :timing) :kind))))
    (is (schedule-store-delete store "schedule-1"))
    (let ((reopened (make-file-schedule-store directory)))
      (is (null (schedule-store-get reopened "schedule-1")))
      (is (null (schedule-store-list reopened))))))

(test a-version-1-document-is-read-as-host-tasks
  (let* ((directory (store-directory))
         (path (merge-pathnames "schedule.json" directory)))
    (with-open-file (stream path :direction :output :if-exists :supersede
                                  :external-format :utf-8)
      (write-string
       (format nil "{\"version\":1,\"entries\":[{\"sessionId\":\"old-session\",\"status\":\"active\",\"record\":{\"id\":\"schedule-7\",\"title\":\"Legacy\",\"prompt\":\"Old reminder\",\"kind\":\"every\",\"everySeconds\":120,\"scheduledAt\":\"2030-01-01T00:00:00.000Z\"}}]}")
       stream))
    (let* ((store (make-file-schedule-store directory))
           (task (schedule-store-get store "schedule-7")))
      (is (equal "Legacy" (getf task :title)))
      (is (eq :this-session (getf task :target)))
      (is (eq :active (getf task :status)))
      (is (eq :every (getf (getf task :timing) :kind)))
      (is (eql 120 (getf (getf task :timing) :every-seconds))))))

(test an-unknown-document-version-is-refused
  (let* ((directory (store-directory))
         (path (merge-pathnames "schedule.json" directory)))
    (with-open-file (stream path :direction :output :if-exists :supersede
                                  :external-format :utf-8)
      (write-string "{\"version\":9,\"tasks\":[]}" stream))
    (is (typep (handler-case (progn (make-file-schedule-store directory) nil)
                 (schedule-log-error (condition) condition))
               'schedule-log-error))))
