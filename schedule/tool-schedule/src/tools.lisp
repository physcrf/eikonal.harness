;;;; tools.lisp --- the four Schedule tools, registered over a supplied service
;;;;
;;;; Port of `registerScheduleTools' in
;;;; `packages/schedule/tool-schedule/src/index.ts'.
;;;;
;;;; Differences from the original:
;;;;   The service is supplied
;;;;     The original acts through the Host `schedule' service on the context.  This
;;;;     port takes four functions, so the tools exist without a service:
;;;;       :LIST   (SESSION-ID)              → a vector of reminder views
;;;;       :CREATE (SESSION-ID ARGS)         → a reminder view
;;;;       :DELETE (SESSION-ID ID)           → :ok or a view
;;;;       :UPDATE (SESSION-ID ARGS)         → a reminder view
;;;;     A function may also raise `SCHEDULE-TOOL-REFUSAL'.
;;;;   A refusal is a condition
;;;;     The original returns `{ code, message }' objects; the tool runtime treats a
;;;;     raised condition as a failed call, so a refusal is raised here and carries
;;;;     the same two members.
;;;;   The delegation depth is resolved at run time
;;;;     The subagent composition is not a dependency of this system, so the depth
;;;;     reader is looked up by name and a port without it schedules at depth zero.

(in-package #:eikonal.harness.schedule.tool-schedule)

(define-condition schedule-tool-refusal (error)
  ((code :initarg :code :reader schedule-tool-refusal-code)
   (message :initarg :message :reader schedule-tool-refusal-message))
  (:report (lambda (condition stream)
             (write-string (schedule-tool-refusal-message condition) stream))))

(defun %refuse (refusal)
  "Raise REFUSAL as a tool refusal."
  (error 'schedule-tool-refusal
         :code (schedule-tool-error-code refusal)
         :message (schedule-tool-error-message refusal)))

(defun %or-refuse (refusal thunk)
  "THUNK's answer, after raising REFUSAL when it is one."
  (when refusal (%refuse refusal))
  (funcall thunk))

(defun %delegation-depth (agent)
  "AGENT's delegation depth, or 0 when AGENT is NIL or the reader is unavailable."
  (let* ((package (find-package "EIKONAL.HARNESS.SUBAGENT.SUBAGENT"))
         (reader (and package (find-symbol "DELEGATION-DEPTH-OF" package))))
    (if (and agent reader (fboundp reader))
        (or (funcall reader agent) 0)
        0)))

(defun %session-id (agent)
  "AGENT's session id, or NIL."
  (let ((session (and agent (eikonal.harness.core.agent:agent-session agent))))
    (and session (eikonal.harness.core.session:session-id session))))

(defun %execute (agent thunk)
  "THUNK's answer for AGENT, refusing an absent or delegated caller first."
  (unless agent
    (%refuse (make-schedule-tool-error :invalid-rule "the reminder tools need a calling agent")))
  (let ((refusal (subagent-caller-refusal (%delegation-depth agent))))
    (when refusal (%refuse refusal)))
  (funcall thunk))

(defun %output (value)
  "VALUE as the tool result the output schema declares."
  (vector (list :type :text :text (eikonal.harness.util.json:json-stringify value))))

(defparameter +output-schema+
  (list "type" "object" "additionalProperties" t)
  "The output schema every reminder tool declares: an opaque JSON object.")

(defun schedule-create-tool (service)
  "The `schedule_create' tool definition over SERVICE."
  (define-tool
    (list :name "schedule_create"
          :description +create-description+
          :parameters (wire-properties (create-parameters))
          :output (list :schema +output-schema+
                        :render (lambda (arguments value)
                                  (declare (ignore arguments))
                                  (%output value)))
          :execute
          (lambda (arguments exec)
            (let ((agent (getf exec :agent)))
              (%execute agent
                        (lambda ()
                          (let ((args (args-from-json arguments)))
                            (%or-refuse
                             (validate-create-args args)
                             (lambda ()
                               (%or-refuse
                                nil
                                (lambda ()
                                  (funcall (getf service :create)
                                           (%session-id agent) args))))))))))
          :present-call (lambda (arguments)
                          (list :card "generic" :title "Create reminder" :kind "other"
                                :raw-input arguments)))))

(defun schedule-list-tool (service)
  "The `schedule_list' tool definition over SERVICE."
  (define-tool
    (list :name "schedule_list"
          :description +list-description+
          :parameters (wire-properties (list-parameters))
          :output (list :schema +output-schema+
                        :render (lambda (arguments value)
                                  (declare (ignore arguments))
                                  (%output value)))
          :execute
          (lambda (arguments exec)
            (declare (ignore arguments))
            (let ((agent (getf exec :agent)))
              (%execute agent
                        (lambda () (funcall (getf service :list) (%session-id agent))))))
          :present-call (lambda (arguments)
                          (declare (ignore arguments))
                          (list :card "generic" :title "List reminders" :kind "read")))))

(defun schedule-delete-tool (service)
  "The `schedule_delete' tool definition over SERVICE."
  (define-tool
    (list :name "schedule_delete"
          :description +delete-description+
          :parameters (wire-properties (delete-parameters))
          :output (list :schema +output-schema+
                        :render (lambda (arguments value)
                                  (declare (ignore arguments))
                                  (%output value)))
          :execute
          (lambda (arguments exec)
            (let ((agent (getf exec :agent)))
              (%execute agent
                        (lambda ()
                          (let* ((args (args-from-json arguments))
                                 (id (getf args :id)))
                            (unless (and (stringp id) (plusp (length id)))
                              (%refuse (make-schedule-tool-error
                                        :invalid-rule
                                        "schedule_delete id must be a non-empty string.")))
                            (funcall (getf service :delete) (%session-id agent) id))))))
          :present-call (lambda (arguments)
                          (list :card "generic" :title "Delete reminder" :kind "other"
                                :raw-input arguments)))))

(defun schedule-update-tool (service)
  "The `schedule_update' tool definition over SERVICE."
  (define-tool
    (list :name "schedule_update"
          :description +update-description+
          :parameters (wire-properties (update-parameters))
          :output (list :schema +output-schema+
                        :render (lambda (arguments value)
                                  (declare (ignore arguments))
                                  (%output value)))
          :execute
          (lambda (arguments exec)
            (let ((agent (getf exec :agent)))
              (%execute agent
                        (lambda ()
                          (let ((args (args-from-json arguments)))
                            (%or-refuse
                             (validate-update-args args)
                             (lambda ()
                               (funcall (getf service :update)
                                        (%session-id agent) args))))))))
          :present-call (lambda (arguments)
                          (list :card "generic" :title "Update reminder" :kind "other"
                                :raw-input arguments)))))

(defun make-schedule-tools (service)
  "The four Schedule tool definitions over SERVICE, in catalog order."
  (list (schedule-create-tool service)
        (schedule-list-tool service)
        (schedule-delete-tool service)
        (schedule-update-tool service)))

(defun register-schedule-tools (ctx service)
  "Register the four Schedule tools on CTX's tool runtime, answering their names."
  (let ((registry (cordis:context-get ctx eikonal.harness.core.tools:+tool-runtime-service-name+)))
    (let ((tools (make-schedule-tools service)))
      (dolist (tool tools)
        (eikonal.harness.core.tools:tool-runtime-register registry ctx tool))
      (mapcar (lambda (tool)
                (eikonal.harness.util.json:json-object-field tool "name"))
              tools))))
