;;;; host-tools.lisp --- the host-task Schedule tools
;;;;
;;;; Port of the tool definitions in `packages/schedule/tool-schedule/src/index.ts'
;;;; after the host-task upgrade: `schedule_create', `schedule_list',
;;;; `schedule_view', and `schedule_edit' over the host store.  The v1
;;;; `schedule_update'/`schedule_delete' tools in TOOLS.LISP are kept only until a
;;;; composition stops asking for them; this file is the surface a deployment
;;;; should register.
;;;;
;;;; Differences from the original:
;;;;   The store is supplied
;;;;     The tools close over a task store instead of resolving a Host service, so
;;;;     they can be tested with the in-memory store and later wired to a durable
;;;;     adapter unchanged.
;;;;   A refusal is a condition
;;;;     Errors the service signals become SCHEDULE-TOOL-REFUSAL, which the tool
;;;;     runtime renders as a failed call.

(in-package #:eikonal.harness.native.tool-schedule)

(alexandria:define-constant +host-create-description+ "Create a scheduled task. At each occurrence of rrule, prompt is delivered to the target session as a scheduled message from the user. The result includes the task id and the next occurrence as scheduledAt in UTC and scheduledAtLocal in the zone of rrule. After downtime, only the latest missed occurrence is delivered. Delivery can repeat after a crash."
  :test #'equalp
  :documentation "The host create tool's description, as the original states it.")

(alexandria:define-constant +host-list-description+ "List scheduled tasks, including tasks created from other sessions. Active tasks come first, ordered by scheduledAt."
  :test #'equalp
  :documentation "The host list tool's description.")

(alexandria:define-constant +host-view-description+ "View one scheduled task by id."
  :test #'equalp
  :documentation "The host view tool's description.")

(alexandria:define-constant +host-edit-description+ "Update, pause, resume, or delete one scheduled task by id. Deleting does not retract queued messages."
  :test #'equalp
  :documentation "The host edit tool's description.")

(alexandria:define-constant +host-title-help+ "Task name in the user's language: action plus object. Omit timing, status, ids, and bracketed suffixes."
  :test #'equalp
  :documentation "The title parameter's description, as the original states it.")

(defun %host-wire-name (value)
  "VALUE, a keyword, as its wire spelling: lower case, `-' as `_'."
  (substitute #\_ #\- (string-downcase (symbol-name value))))

(defun %host-json-task (task)
  "TASK as the JSON-ready object the tool answers."
  (list "id" (getf task :id)
        "title" (getf task :title)
        "prompt" (getf task :prompt)
        "target" (case (getf task :target)
                   (:this-session "this_session")
                   (:new-once "new_once")
                   (t (%host-wire-name (getf task :target))))
        "status" (%host-wire-name (getf task :status))
        "scheduledAt" (getf task :scheduled-at)
        "createdAt" (getf task :created-at)
        "updatedAt" (getf task :updated-at)
        "revision" (getf task :revision)
        "timing" (let ((timing (getf task :timing)))
                   (case (getf timing :kind)
                     (:rrule (list "kind" "rrule" "rrule" (getf timing :rrule)))
                     (t (list "kind" (string-downcase (symbol-name (getf timing :kind)))))))))

(defun %host-json-value (value)
  "VALUE, a service answer, as a JSON-ready object."
  (cond
    ((and (consp value) (getf value :task))
     (append (list "task" (%host-json-task (getf value :task)))
             (when (getf value :deleted) (list "deleted" t))))
    ((and (consp value) (getf value :items))
     (list "items" (map 'vector #'%host-json-task (getf value :items))
           "shown" (getf value :shown)
           "total" (getf value :total)
           "limit" (getf value :limit)
           "offset" (getf value :offset)))
    ((and (consp value) (getf value :code))
     (append (list "id" (getf value :id)
                   "code" (%host-wire-name (getf value :code)))
             (when (getf value :message) (list "message" (getf value :message)))))
    ((and (consp value) (getf value :id) (getf value :title))
     (%host-json-task value))
    ((vectorp value) (map 'vector #'%host-json-task value))
    (t value)))

(defun %host-arg (arguments name)
  (eikonal.harness.util.json:json-object-field arguments name))

(defun %host-target (value)
  (let ((target (or value "this_session")))
    (cond ((equal target "this_session") :this-session)
          ((equal target "new_once") :new-once)
          ((equal target "new") :new)
          (t (error 'eikonal.harness.native.schedule:schedule-input-error
                    :code :invalid-rule
                    :message (format nil "target ~s is not this_session, new_once, or new" target))))))

(defun %host-status (value)
  (cond ((equal value "active") :active)
        ((equal value "paused") :paused)
        ((equal value "ended") :ended)
        (t (error 'eikonal.harness.native.schedule:schedule-input-error
                  :code :invalid-rule
                  :message (format nil "status ~s is not active, paused, or ended" value)))))

(defun %host-edit-patch (patch)
  "PATCH, the wire object, as the keyword plist EDIT-HOST-TASK takes."
  (let ((lisp '()))
    (when (and patch (plusp (length patch)))
      (dolist (key '("title" "prompt" "rrule" "target" "status"))
        (let ((value (json-object-field patch key)))
          (when value
            (case (intern (string-upcase key) :keyword)
              (:title (setf (getf lisp :title) value))
              (:prompt (setf (getf lisp :prompt) value))
              (:rrule (setf (getf lisp :timing) (list :kind :rrule :rrule value)))
              (:target (setf (getf lisp :target) (%host-target value)))
              (:status (setf (getf lisp :status) (%host-status value))))))))
    lisp))

(defun %host-tool (name description parameters execute present-title)
  "One host-task tool definition."
  (define-tool
    (list :name name
          :description description
          :parameters (wire-properties parameters)
          :output (list :schema +output-schema+
                        :render (lambda (arguments value)
                                  (declare (ignore arguments))
                                  (%output value)))
          :execute execute
          :present-call (lambda (arguments)
                          (list :card "generic" :title present-title :kind "other"
                                :raw-input arguments)))))

(defun %host-execute (agent thunk)
  "Run THUNK for AGENT, refusing a delegated caller, and translate refusals."
  (%execute agent
            (lambda ()
              (handler-case (funcall thunk)
                (schedule-input-error (condition)
                  (error 'schedule-tool-refusal
                         :code (eikonal.harness.native.schedule:schedule-input-error-code condition)
                         :message (eikonal.harness.native.schedule:schedule-input-error-message condition)))))))

(defun schedule-host-create-tool (store)
  "The host `schedule_create' tool over STORE."
  (%host-tool
   "schedule_create" +host-create-description+
   (list :title (list :type "string" :required t
                      :description +host-title-help+)
         :prompt (list :type "string" :required t
                       :description "The instruction the task runs later.")
         :rrule (list :type "string" :required t
                      :description "One DTSTART line and one RRULE line, for example \"DTSTART:20261013T090000Z\\nRRULE:FREQ=DAILY\".")
         :target (list :type "string" :required t
                       :description "this_session, new_once, or new."))
   (lambda (arguments exec)
     (let ((agent (execution-agent exec)))
       (%host-execute
        agent
        (lambda ()
          (%host-json-value
           (host-service-create
            store
            :title (%host-arg arguments "title")
            :prompt (%host-arg arguments "prompt")
            :timing (list :kind :rrule :rrule (%host-arg arguments "rrule"))
            :target (%host-target (%host-arg arguments "target"))
            :creator-session-id (%session-id agent)
            :now (cosmokit:now-milliseconds)))))))
   "Create scheduled task"))

(defun schedule-host-list-tool (store)
  "The host `schedule_list' tool over STORE."
  (%host-tool
   "schedule_list" +host-list-description+
   (list :limit (list :type "integer" :description "Page size, 1 through 100.")
         :offset (list :type "integer" :description "Tasks to skip.")
         :active (list :type "boolean" :description "Only active tasks when true."))
   (lambda (arguments exec)
     (let ((agent (execution-agent exec)))
       (%host-execute
        agent
        (lambda ()
          (%host-json-value
           (host-service-list store
                              :limit (%host-arg arguments "limit")
                              :offset (%host-arg arguments "offset")
                              :active (%host-arg arguments "active")))))))
   "List scheduled tasks"))

(defun schedule-host-view-tool (store)
  "The host `schedule_view' tool over STORE."
  (%host-tool
   "schedule_view" +host-view-description+
   (list :id (list :type "string" :required t :description "The task id."))
   (lambda (arguments exec)
     (let ((agent (execution-agent exec)))
       (%host-execute
        agent
        (lambda ()
          (%host-json-value (host-service-view store (%host-arg arguments "id")))))))
   "View scheduled task"))

(defun schedule-host-edit-tool (store)
  "The host `schedule_edit' tool over STORE."
  (%host-tool
   "schedule_edit" +host-edit-description+
   (list :id (list :type "string" :required t :description "The task id.")
         :action (list :type "string" :required t
                       :description "update or delete."
                       :enum (vector "update" "delete"))
         :patch (list :type "object" :additional-properties nil
                      :description "Fields to replace on an update."
                      :properties (list :title (list :type "string")
                                        :prompt (list :type "string")
                                        :rrule (list :type "string")
                                        :target (list :type "string")
                                        :status (list :type "string")))
         :expected-revision (list :type "integer"
                                  :description "The revision the caller read."))
   (lambda (arguments exec)
     (let ((agent (execution-agent exec)))
       (%host-execute
        agent
        (lambda ()
          (let ((action (%host-arg arguments "action")))
            (%host-json-value
             (host-service-edit
              store
              (list :id (%host-arg arguments "id")
                    :action (if (equal action "delete") :delete :update)
                    :patch (%host-edit-patch (%host-arg arguments "patch"))
                    :expected-revision (%host-arg arguments "expected-revision"))
              :now (cosmokit:now-milliseconds))))))))
   "Edit scheduled task"))

(defun make-host-schedule-tools (store)
  "The four host-task tool definitions over STORE, in catalog order."
  (list (schedule-host-create-tool store)
        (schedule-host-list-tool store)
        (schedule-host-view-tool store)
        (schedule-host-edit-tool store)))

(defun register-host-schedule-tools (context registry store)
  "Register the host-task tools on REGISTRY in CONTEXT, answering their disposers.

CONTEXT is the registration context the tool registry files the registration
under; REGISTRY is the tool-runtime instance the composition supplies; STORE is
the task store the four closures read.  Nothing here resolves a service.
Answers the disposers in registration order."
  (loop for tool in (make-host-schedule-tools store)
        collect (tool-runtime-register registry context tool)))
