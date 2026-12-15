;;;; index.lisp --- the model-facing sequential `workflow' tool
;;;;
;;;; The tool is a linear complement to TOOL-WORKFLOW's fan-out plan: the model
;;;; supplies an ordered list of prompts, each step runs in a fresh subagent,
;;;; and the previous step's text is supplied to the next unless the step opts
;;;; out.  This is the execution shape the editor previously implemented in its
;;;; own chat adapter; the agent-facing capability now belongs to the harness.

(in-package #:eikonal.harness.native.tool-workflow-sequential)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schema-object
   (list :tool-name (schema-default (schema-min (schema-string) 1) "workflow")
         :provider (schema-default (schema-min (schema-string) 1) "spawn")))
  "The model-facing name and the subagent provider the tool delegates to.")

(alexandria:define-constant +workflow-max-steps+ 8
  :test #'equalp
  :documentation "The largest number of steps one workflow call accepts.")

(defun resolve-config (config)
  "Validate CONFIG and answer the deployment plist the service registers under."
  (multiple-value-bind (resolved issues)
      (schema-validate +config-schema+ config)
    (when issues
      (error 'validation-error :issues issues))
    (list :tool-name (getf resolved :tool-name)
          :provider (getf resolved :provider))))

;;; ---------------------------------------------------------------------------
;;; Execution
;;; ---------------------------------------------------------------------------

(defun workflow-step-value (step)
  "Read STEP's prompt/label/use_previous members as a plist.

`use_previous' defaults to true when the member is absent; an explicit JSON
false must stay false, so presence is tested separately from the value."
  (let ((prompt (json-object-field step "prompt"))
        (label (json-object-field step "label")))
    (multiple-value-bind (use-previous present)
        (json-object-field step "use_previous")
      (unless (and (stringp prompt) (plusp (length prompt)))
        (error "workflow: each step needs a non-empty \"prompt\" string"))
      (list :prompt prompt
            :label (and (stringp label) (plusp (length label)) label)
            :use-previous (if present (and use-previous t) t)))))

(defun workflow-output-text (value)
  "Extract the text blocks from a settled subagent run's foreground value."
  (let ((blocks (loop for (key val) on value by #'cddr
                      when (equal key "output") return val)))
    (if (null blocks)
        ""
        (with-output-to-string (out)
          (loop for block across (coerce blocks 'vector)
                for type = (getf block :type)
                when (or (eq type :text)
                         (and (stringp type) (string= "text" type)))
                  do (write-string (or (getf block :text) "") out))))))

(defun run-workflow (arguments exec subagents provider)
  "Run one sequential workflow and answer the text given to the parent model.

Each step starts a fresh `spawn' subagent through SUBAGENTS under PROVIDER, the
previous step's text is appended to the next prompt unless the step sets
`use_previous' to false, and the parent receives the collected step results."
  (let* ((raw (json-object-field arguments "steps"))
         (steps (and raw (coerce raw 'list)))
         (name (json-object-field arguments "name"))
         (parent (execution-agent exec)))
    (unless parent
      (error "workflow: no calling agent"))
    (unless subagents
      (error "workflow: the subagent runtime is not available"))
    (unless (and steps (<= 1 (length steps) +workflow-max-steps+))
      (error "workflow: \"steps\" must contain between 1 and ~d steps"
             +workflow-max-steps+))
    (let ((previous "")
          (results '()))
      (loop for raw-step in steps
            for index from 1
            do (let* ((step (workflow-step-value raw-step))
                      (prompt (getf step :prompt))
                      (use-previous (getf step :use-previous))
                      (label (or (getf step :label)
                                 (format nil "workflow step ~d" index)))
                      (full-prompt
                        (if (and use-previous (plusp (length previous)))
                            (format nil "~a~%~%Previous step result:~%~a"
                                    prompt previous)
                            prompt))
                      (run (subagent-runtime-start
                            subagents provider
                            (list :label label
                                  :prompt (vector (list :type :text
                                                        :text full-prompt))
                                  :parent parent
                                  :signal (execution-signal exec))))
                      (value (settle-foreground-run run))
                      (text (workflow-output-text value)))
                 (push (list :label label :text text) results)
                 (setf previous text)))
      (with-output-to-string (out)
        (format out "Workflow~@[ \"~a\"~] completed (~d step~:p).~%"
                (and (stringp name) (plusp (length name)) name)
                (length steps))
        (loop for result in (nreverse results)
              for index from 1
              do (format out "~%Step ~d (~a):~%~a~%"
                         index (getf result :label) (getf result :text)))))))

;;; ---------------------------------------------------------------------------
;;; The tool definition and registration
;;; ---------------------------------------------------------------------------

(defun workflow-tool-definition (subagents provider config)
  "The `workflow' tool definition over SUBAGENTS and PROVIDER."
  (define-tool
   (list :name (getf config :tool-name)
         :description
         (concatenate
          'string
          "Run a short sequential workflow: each step delegates to a fresh subagent, "
          "and the previous step's text is passed to the next step unless the step sets "
          "use_previous to false. Use this for a linear chain whose steps build on each "
          "other; for work that fans out across many independent pieces (parallel steps, "
          "pipelined items, per-agent structured output), use workflow-plan instead.")
         :parameters
         (list "steps"
               (list "type" "array" "required" t
                     "description"
                     (format nil "Ordered workflow steps (1-~d; checked at execution)."
                             +workflow-max-steps+)
                     "items"
                     (list "type" "object"
                           "additionalProperties" nil
                           "properties"
                           (list "prompt"
                                 (list "type" "string" "required" t
                                       "description" "The step's standalone task prompt.")
                                 "label"
                                 (list "type" "string"
                                       "description" "Optional short label for the step.")
                                 "use_previous"
                                 (list "type" "boolean"
                                       "description"
                                       "Append the previous step's text to this prompt. Defaults to true."))))
               "name"
               (list "type" "string"
                     "description" "Optional workflow name."))
         :output (list :schema
                       (list "type" "object"
                             "additionalProperties" nil
                             "properties"
                             (list "text" (list "type" "string" "required" t)))
                       :render (lambda (arguments value)
                                 (declare (ignore arguments))
                                 (vector (list :type :text
                                               :text (or (nth-value
                                                          0
                                                          (json-object-field
                                                           value "text"))
                                                         "")))))
         :execute (lambda (arguments exec)
                    (list "text" (run-workflow arguments exec subagents provider))))))

(defun register-tool-workflow-sequential (ctx tools subagents config)
  "Register the sequential workflow tool, answering its disposer."
  (let ((resolved (resolve-config config)))
    (tool-runtime-register
     tools ctx
     (workflow-tool-definition subagents (getf resolved :provider) resolved))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service tool-workflow-sequential-service
    (:mixins disposable-service-mixin
     :documentation
     "The model-facing sequential workflow tool.

CONTEXT is the registration context, TOOLS the tool runtime, SUBAGENTS the
subagent runtime, and CONFIGURATION the tool-name/provider pair ACTIVATE
validates before registering anything.")
  ((context :initarg :context :reader tool-workflow-sequential-service-context)
   (tools :initarg :tools :reader tool-workflow-sequential-service-tools)
   (subagents :initarg :subagents
              :reader tool-workflow-sequential-service-subagents)
   (configuration :initarg :configuration :initform nil
                  :reader tool-workflow-sequential-service-configuration)))

(defmethod activate ((service tool-workflow-sequential-service))
  (service-add-disposer
   service
   (register-tool-workflow-sequential
    (tool-workflow-sequential-service-context service)
    (tool-workflow-sequential-service-tools service)
    (tool-workflow-sequential-service-subagents service)
    (tool-workflow-sequential-service-configuration service)))
  service)
