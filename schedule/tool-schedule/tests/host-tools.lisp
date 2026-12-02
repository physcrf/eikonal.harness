;;;; host-tools.lisp --- the host-task Schedule tools

(in-package #:eikonal.harness.schedule.tool-schedule/tests)

(in-suite tool-schedule-suite)

(defun host-store ()
  (eikonal.harness.schedule.schedule:make-memory-schedule-store))

(defun host-tool-named (name store)
  (find-if (lambda (tool) (equal name (json-object-field tool "name")))
           (make-host-schedule-tools store)))

(defun host-agent (&optional (id "session-1"))
  (make-instance 'eikonal.harness.native.agent:agent
                 :id id
                 :session (eikonal.harness.native.session:session-create id)
                 :inbox nil))

(defun host-execute (name store arguments &key agent)
  (execute-tool (host-tool-named name store) arguments
                :agent (or agent (host-agent))))

(test the-host-catalog-is-create-list-view-edit
  (is (equal '("schedule_create" "schedule_list" "schedule_view" "schedule_edit")
             (mapcar (lambda (tool) (json-object-field tool "name"))
                     (make-host-schedule-tools (host-store))))))

(test create-stores-an-rrule-task-on-the-requested-target
  (let* ((store (host-store))
         (result (host-execute
                  "schedule_create" store
                  (list "title" "Queue check"
                        "prompt" "Check the queue"
                        "rrule" (format nil "DTSTART:20300101T090000Z~%RRULE:FREQ=DAILY")
                        "target" "new_once"))))
    (is (equal "Queue check" (json-object-field result "title")))
    (is (equal "new_once" (json-object-field result "target")))
    (is (equal "active" (json-object-field result "status")))
    (is (equal "2030-01-01T09:00:00.000Z" (json-object-field result "scheduledAt")))
    (is (equal "schedule-1" (json-object-field result "id")))
    (is (= 1 (length (eikonal.harness.schedule.schedule:schedule-store-list store))))))

(test list-pages-and-view-reads
  (let ((store (host-store)))
    (dotimes (index 3)
      (host-execute "schedule_create" store
                    (list "title" (format nil "Task ~d" index)
                          "prompt" "p"
                          "rrule" (format nil "DTSTART:20300101T090000Z~%RRULE:FREQ=DAILY")
                          "target" "this_session")))
    (let ((page (host-execute "schedule_list" store (list "limit" 2 "offset" 1))))
      (is (= 3 (json-object-field page "total")))
      (is (= 2 (json-object-field page "shown")))
      (is (equal "schedule-2" (json-object-field (aref (json-object-field page "items") 0) "id"))))
    (let ((view (host-execute "schedule_view" store (list "id" "schedule-2"))))
      (is (equal "Task 1" (json-object-field (json-object-field view "task") "title"))))
    (let ((miss (host-execute "schedule_view" store (list "id" "absent"))))
      (is (equal "schedule_not_found" (json-object-field miss "code"))))))

(test edit-updates-and-deletes-by-id
  (let ((store (host-store)))
    (let ((created (host-execute "schedule_create" store
                                 (list "title" "Old"
                                       "prompt" "p"
                                       "rrule" (format nil "DTSTART:20300101T090000Z~%RRULE:FREQ=DAILY")
                                       "target" "this_session"))))
      (let ((updated (host-execute "schedule_edit" store
                                   (list "id" (json-object-field created "id")
                                         "action" "update"
                                         "patch" (list "title" "New")
                                         "expected-revision" 0))))
        (is (equal "New" (json-object-field (json-object-field updated "task") "title"))))
      (let ((deleted (host-execute "schedule_edit" store
                                   (list "id" (json-object-field created "id")
                                         "action" "delete"))))
        (is (json-object-field deleted "deleted")))
      (is (zerop (length (eikonal.harness.schedule.schedule:schedule-store-list store)))))))

(test a-bad-rrule-is-refused-without-storing
  (let ((store (host-store)))
    (let ((caught nil))
      (handler-case (host-execute "schedule_create" store
                                  (list "title" "Bad" "prompt" "p"
                                        "rrule" "not a rule" "target" "this_session"))
        (schedule-tool-refusal (condition)
          (setf caught (schedule-tool-refusal-code condition))))
      (is (eq :invalid-rule caught)))
    (is (zerop (length (eikonal.harness.schedule.schedule:schedule-store-list store))))))

(test a-call-without-an-agent-is-refused
  (let* ((store (host-store))
         (tool (host-tool-named "schedule_list" store)))
    (let ((caught nil))
      (handler-case (funcall (json-object-field tool "execute") +empty-object+ (list :agent nil :signal nil))
        (schedule-tool-refusal (condition)
          (setf caught (schedule-tool-refusal-code condition))))
      (is (eq :invalid-rule caught)))))
