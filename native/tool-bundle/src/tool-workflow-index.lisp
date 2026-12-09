;;;; index.lisp --- the model-facing `workflow' tool as a native service
;;;;
;;;; Port of `packages/workflow/tool-workflow/src/index.ts'.  The tool owns what the model sees —
;;;; the parameter schema, the usage guidance, and the rendered result — and delegates validation
;;;; and execution to the seam's `workflow-engine'.
;;;;
;;;; Differences from the original:
;;;;   A plan replaces the script
;;;;     The original's `script' parameter is JavaScript executed in a realm.  This port has no JS
;;;;     engine, so the parameter is `plan': the same orchestration expressed as JSON data (agent,
;;;;     parallel, pipeline, phase, log steps).  The description documents the vocabulary at the
;;;;     point the model writes it, and nothing in it can run host code.
;;;;   No `args' or `run_in_background' yet
;;;;     `args' exists upstream because the script reads it as a global; a plan cannot, so an
;;;;     argument it never reads would be a footgun.  Background execution would register the run
;;;;     as a `ctx.jobs' job; the plan interpreter runs synchronously, so the tool waits, which is
;;;;     what the original's foreground path does.
;;;;   The plugin tail is a native service
;;;;     `defplugin-class' with an `:inject' list and a `CONFIG' validator becomes
;;;;     TOOL-WORKFLOW-SERVICE: the tool registry, the prompt registry, and the workflow engine are
;;;;     constructor arguments, and the registration context is the instance's own slot, so the
;;;;     tool body never resolves a service through a context lookup.  ACTIVATE resolves the
;;;;     configuration and keeps every disposer; DEACTIVATE withdraws them in reverse.
;;;;   `apply' is REGISTER-TOOL-WORKFLOW
;;;;     `apply' is CL:APPLY, which the package lock forbids rebinding, so the entry point is
;;;;     REGISTER-TOOL-WORKFLOW; the service calls the same function.

(in-package #:eikonal.harness.native.tool-workflow)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-workflow-name+ "tool-workflow"
  :test #'equalp
  :documentation "The module's diagnostic name, as the original's `name' export spells it.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(defparameter +tool-workflow-inject+
  (list +tool-runtime-service-name+
        +workflow-engine-service-name+
        +system-prompt-service-name+)
  "The three services the original plugin declared: the tool registry, the
workflow engine, and the prompt registry.

A list rather than a vector: the inject resolver reads a list as service names and
refuses anything else.  The native service takes the three instances as
constructor arguments; this constant is the row's dependency spelling.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;;;

(defparameter +config-schema+
  (schema-object
   (list :tool-name (schema-default (schema-string) "workflow")
         :max-result-chars
         (schema-default
          (schema-min (schema-number) 1) 50000)))
  "The model-facing tool name and the rendered-result ceiling.")

(defun resolve-tool-workflow-config (config)
  "Validate CONFIG and answer the deployment plist the service registers under.

A missing `tool-name' or `max-result-chars' takes the schema's default, and a cap
below one is refused before any registration, so a bad deployment leaves the
registries untouched."
  (multiple-value-bind (resolved issues)
      (schema-validate +config-schema+ config)
    (when issues
      (error 'validation-error :issues issues))
    (list :tool-name (getf resolved :tool-name)
          :max-result-chars (getf resolved :max-result-chars))))

;;; ---------------------------------------------------------------------------
;;; What the model reads
;;;;

(defparameter +workflow-description+
  (concatenate
   'string
   "Run a workflow plan that orchestrates subagents. Use this for work that fans out across many "
   "independent pieces — an audit over many files, a migration, multi-angle research, adversarial "
   "verification of findings — where you state the orchestration as data instead of delegating "
   "turn by turn. For one or two delegations, prefer plain subagent calls.\n\n"
   "The plan is an object with a `steps` array; each step states exactly one member:\n"
   "  {\"agent\": {\"prompt\": …, \"label\": …, \"schema\": {…}, \"provider\": …, \"model\": …}} — one child agent.\n"
   "  {\"parallel\": [{\"prompt\": …}, …]} — several children; the step's value is one entry per call.\n"
   "  {\"pipeline\": {\"items\": [ … ], \"stages\": [{\"prompt\": …}, …]}} — every item runs through the stages "
   "in order; each stage's prompt is followed by the item's JSON, so a stage prompt describes the work "
   "and the item is the input.\n"
   "  {\"phase\": \"title\"} — a progress marker grouping the agents after it.\n"
   "  {\"log\": \"message\"} — one narration line.\n\n"
   "Every step runs in order. A child that fails becomes null in the result and the plan continues; "
   "a tripped cap ends the run. The result is one entry per step, so an `agent` step answers its text "
   "or structured value, `parallel` an array, and `pipeline` an array per item.")
  "The tool description, carrying the plan vocabulary.")

(defun workflow-guidance (tool-name)
  "The explicit-ask usage guidance for TOOL-NAME.

The name is interpolated because a deployment may mount this tool beside another
workflow-shaped one: guidance that says \"the workflow tool\" would then point at the
wrong surface."
  (format nil
          "Use the ~a tool ONLY when the user explicitly asks for a workflow or for large multi-agent orchestration: you write a plan that fans work out across many subagents with phases and structured results. For one or two delegations, prefer plain subagent calls; for a short linear chain, prefer a sequential workflow tool when the deployment offers one."
          tool-name))

(defun workflow-parameters ()
  "The tool's parameter object."
  (list "meta"
        (list "type" "object" "required" t "additionalProperties" nil
              "description" "The workflow identity as plain JSON: name (kebab-case) and description (one line), optionally whenToUse and phases."
              "properties"
              (list "name" (list "type" "string" "required" t
                                 "description" "Short kebab-case workflow name.")
                    "description" (list "type" "string" "required" t
                                        "description" "One-line description of what the workflow does.")
                    "whenToUse" (list "type" "string"
                                      "description" "Optional guidance on when this workflow applies.")
                    "phases" (list "type" "array"
                                   "description" "Optional phase declarations matched by phase steps."
                                   "items" (list "type" "object" "additionalProperties" t
                                                 "properties"
                                                 (list "title" (list "type" "string" "required" t
                                                                     "description" "The phase title a phase step matches by exact string.")
                                                       "detail" (list "type" "string"
                                                                      "description" "Optional one-line description of the phase."))))))
        "plan"
        (list "type" "object" "required" t "additionalProperties" t
              "description" "The orchestration: a steps array whose entries are agent, parallel, pipeline, phase, or log steps (see the tool description).")))

;;; ---------------------------------------------------------------------------
;;; Execution
;;;;

(defun %run-value-p (run)
  "Whether RUN produced a value worth rendering."
  (not (null (eikonal.harness.native.workflow:workflow-run-value run))))

(eikonal.harness.util.closed-set:define-closed-set +workflow-run-statuses+
    workflow-run-status-p
  (:completed :cancelled :error))

(defun %workflow-failure-text (status error-text)
  "The parent-facing error for a cancelled or failed RUN."
  (error "~a" (stop-reason-error (if (eq status :cancelled) :cancelled :error)
                                 error-text)))

(eikonal.harness.util.closed-set:define-closed-dispatch %workflow-text-by-status
    (status run config) +workflow-run-statuses+
  (:completed
   (let ((meta (eikonal.harness.native.workflow:workflow-run-meta run)))
     (render-workflow-result
      (eikonal.harness.native.workflow:workflow-meta-name meta)
      (eikonal.harness.native.workflow:workflow-run-agents-started run)
      (eikonal.harness.native.workflow:workflow-run-value run)
      (getf config :max-result-chars)
      (%run-value-p run))))
  (:cancelled
   (%workflow-failure-text status
                           (eikonal.harness.native.workflow:workflow-run-error run)))
  (:error
   (%workflow-failure-text status
                           (eikonal.harness.native.workflow:workflow-run-error run))))

(defun %workflow-text (run config)
  "The parent-facing text for a settled RUN."
  (%workflow-text-by-status (eikonal.harness.native.workflow:workflow-run-status run)
                            run config))

(defun workflow-tool-definition (engine config)
  "The `workflow' tool definition over ENGINE, the seam's workflow engine."
  (eikonal.harness.native.tools:define-tool
   (list :name (getf config :tool-name)
         :description +workflow-description+
         :parameters (workflow-parameters)
         :output (list :schema (list "type" "string")
                       :render (lambda (arguments value)
                                 (declare (ignore arguments))
                                 (vector (list :type :text :text value))))
         :execute
         (lambda (arguments exec)
           (let* ((run (eikonal.harness.native.workflow:workflow-engine-start
                        engine
                        (list :meta (json-object-field arguments "meta")
                              :plan (json-object-field arguments "plan")
                              :parent (execution-agent exec)
                              :signal (execution-signal exec)))))
             (%workflow-text run config)))
         :present-call
         (lambda (arguments)
           (let ((meta (json-object-field arguments "meta")))
             (list :card :generic
                   :title (format nil "Run workflow ~a"
                                  (or (json-object-field meta "name") "workflow"))
                   :kind :other
                   :raw-input (json-object-field arguments "plan")))))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun register-tool-workflow (ctx services config)
  "Register the `workflow' tool and its explicit-ask guidance through CTX.

CTX is the registration context; SERVICES is the plist of the tool registry, the
prompt registry, and the workflow engine instances the tool reads, so the
composition wires the dependencies instead of the tool looking them up.  Answers
the disposers, in registration order, that withdraw everything this call started.

The configuration is resolved first, so a deployment with an unusable tool name or
result cap registers nothing at all."
  (dolist (key '(:tools :prompts :engine))
    (unless (getf services key)
      (error "tool-workflow: the ~a service was not supplied" key)))
  (let ((resolved (resolve-tool-workflow-config config))
        (tools (getf services :tools))
        (prompts (getf services :prompts))
        (engine (getf services :engine))
        (disposers '()))
    (flet ((remember (disposer) (push disposer disposers)))
      ;; The guidance precedes the registration in the original's `apply', and the
      ;; two are withdrawn in the reverse order by DEACTIVATE.
      (remember
       (system-prompt-section
        prompts ctx
        (list :name "tool:workflow"
              :order (system-prompt-get-section-order prompts :tool-workflow)
              :text (workflow-guidance (getf resolved :tool-name)))))
      (remember
       (tool-runtime-register tools ctx
                              (workflow-tool-definition engine resolved))))
    (nreverse disposers)))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service tool-workflow-service
    (:mixins disposable-service-mixin
     :documentation
     "The model-facing `workflow' tool and its explicit-ask guidance.

CONTEXT is the registration context; SERVICES is the plist of the tool registry,
the prompt registry, and the workflow engine instances the tool reads, so the
composition wires the dependencies instead of the tool looking them up.  ACTIVATE
resolves the configuration and keeps every registration's disposer; DEACTIVATE
withdraws them in reverse order.")
  ((context :initarg :context :reader tool-workflow-service-context)
   (services :initarg :services :reader tool-workflow-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader tool-workflow-service-configuration)))

(defmethod activate ((service tool-workflow-service))
  "Register the `workflow' tool and its usage guidance.

The configuration is resolved first, so a deployment with an unusable tool name or
result cap registers nothing at all."
  (service-add-disposers
   service
   (register-tool-workflow (tool-workflow-service-context service)
                           (tool-workflow-service-services service)
                           (tool-workflow-service-configuration service)))
  service)
