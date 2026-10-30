;;;; host-service.lisp --- the host-wide service over the task store

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun service-store ()
  (make-memory-schedule-store))

(defun service-task (&rest overrides)
  (apply #'make-host-task
         (append overrides
                 (list :id "schedule-1"
                       :title "Queue check"
                       :prompt "Check the queue"
                       :timing (list :kind :after :after-seconds 60)
                       :target :this-session
                       :now (task-now)))))

(test create-allocates-an-id-and-stores-the-task
  (let* ((store (service-store))
         (task (host-service-create store
                                    :title "Queue check"
                                    :prompt "Check the queue"
                                    :timing (list :kind :after :after-seconds 60)
                                    :now (task-now))))
    (is (equal "schedule-1" (getf task :id)))
    (is (equal "schedule-1" (getf (schedule-store-get store "schedule-1") :id)))
    ;; The next allocation is not the same id.
    (is (equal "schedule-2"
               (getf (host-service-create store
                                          :title "Second"
                                          :prompt "Second prompt"
                                          :timing (list :kind :after :after-seconds 60)
                                          :now (task-now))
                     :id)))))

(test list-pages-with-totals-and-filters
  (let ((store (service-store)))
    (dotimes (index 3)
      (schedule-store-put store (service-task :id (format nil "schedule-~d" (1+ index)))))
    (schedule-store-put store (service-task :id "paused" :status :paused))
    (let ((page (host-service-list store :limit 2 :offset 1)))
      (is (= 4 (getf page :total)))
      (is (= 2 (getf page :shown)))
      (is (= 2 (length (getf page :items))))
      (is (equal "schedule-2" (getf (aref (getf page :items) 0) :id))))
    (let ((active (host-service-list store :active t)))
      (is (= 3 (getf active :total)))
      (is (notany (lambda (task) (eq (getf task :status) :paused))
                  (coerce (getf active :items) 'list))))
    (is (= 4 (length (host-service-catalog store))))))

(test view-answers-the-task-or-a-typed-miss
  (let ((store (service-store)))
    (schedule-store-put store (service-task))
    (is (equal "Queue check" (getf (getf (host-service-view store "schedule-1") :task) :title)))
    (is (eq :schedule-not-found (getf (host-service-view store "absent") :code)))))

(test edit-updates-deletes-and-reports-conflicts
  (let ((store (service-store)))
    (schedule-store-put store (service-task))
    (let ((updated (host-service-edit store
                                      (list :id "schedule-1" :action :update
                                            :patch (list :title "Renamed")
                                            :expected-revision 0)
                                      :now (task-now))))
      (is (equal "Renamed" (getf (getf updated :task) :title)))
      (is (eql 1 (host-task-revision (getf updated :task)))))
    ;; A stale revision is a conflict, and the stored task stays as it was.
    (is (eq :schedule-conflict
            (getf (host-service-edit store
                                     (list :id "schedule-1" :action :update
                                           :patch (list :title "Newer")
                                           :expected-revision 0)
                                     :now (task-now))
                  :code)))
    (is (equal "Renamed" (getf (schedule-store-get store "schedule-1") :title)))
    ;; Delete removes it and a second delete misses.
    (is (getf (host-service-edit store (list :id "schedule-1" :action :delete))
              :deleted))
    (is (null (schedule-store-get store "schedule-1")))
    (is (eq :schedule-not-found
            (getf (host-service-edit store (list :id "schedule-1" :action :delete))
                  :code)))))

(test malformed-edits-are-refused
  (let ((store (service-store)))
    (schedule-store-put store (service-task))
    (flet ((code-of (request)
             (handler-case (progn (host-service-edit store request :now (task-now)) nil)
               (schedule-input-error (condition) (schedule-input-error-code condition)))))
      (is (eq :invalid-rule (code-of (list :id "schedule-1" :action :update))))
      (is (eq :invalid-rule
              (code-of (list :id "schedule-1" :action :update
                             :patch (list :unknown 1)))))
      (is (eq :invalid-rule (code-of (list :id "schedule-1" :action :archive)))))))
