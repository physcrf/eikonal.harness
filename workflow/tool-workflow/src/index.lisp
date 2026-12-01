;;;; index.lisp --- the model-facing `workflow' tool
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

(in-package #:eikonal.harness.workflow.tool-workflow)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;;;

(defparameter +config-schema+
  (schemastery:schema-object
   (list :tool-name (schemastery:schema-default (schemastery:schema-string) "workflow")
         :max-result-chars
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-number) 1) 50000)))
  "The model-facing tool name and the rendered-result ceiling.")

(defun resolve-tool-workflow-config (config)
  "CONFIG validated and defaulted, as a plist."
  (let ((resolved (schemastery:schema-validate +config-schema+ (or config '()))))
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
  (not (null (eikonal.harness.workflow.workflow:workflow-run-value run))))

(defun %workflow-text (run config)
  "The parent-facing text for a settled RUN."
  (let ((meta (eikonal.harness.workflow.workflow:workflow-run-meta run))
        (status (eikonal.harness.workflow.workflow:workflow-run-status run))
        (error-text (eikonal.harness.workflow.workflow:workflow-run-error run)))
    (ecase status
      (:completed
       (render-workflow-result
        (eikonal.harness.workflow.workflow:workflow-meta-name meta)
        (eikonal.harness.workflow.workflow:workflow-run-agents-started run)
        (eikonal.harness.workflow.workflow:workflow-run-value run)
        (getf config :max-result-chars)
        (%run-value-p run)))
      ((:cancelled :error)
       (error "~a" (stop-reason-error (if (eq status :cancelled) :cancelled :error) error-text))))))

(defun workflow-tool-definition (workflow-ctx config)
  "The `workflow' tool definition over WORKFLOW-CTX's seams."
  (let ((engine (cordis:context-get workflow-ctx eikonal.harness.workflow.workflow:+workflow-engine-service-name+))
        (ctx workflow-ctx))
    (declare (ignore ctx))
    (eikonal.harness.core.tools:define-tool
     (list :name (getf config :tool-name)
           :description +workflow-description+
           :parameters (workflow-parameters)
           :output (list :schema (list "type" "string")
                         :render (lambda (arguments value)
                                   (declare (ignore arguments))
                                   (vector (list :type :text :text value))))
           :execute
           (lambda (arguments exec)
             (let* ((run (eikonal.harness.workflow.workflow:workflow-engine-start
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
                     :raw-input (json-object-field arguments "plan"))))))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;;;

(defparameter +inject+
  (list eikonal.harness.core.tools:+tool-runtime-service-name+
        eikonal.harness.workflow.workflow:+workflow-engine-service-name+
        eikonal.harness.core.system-prompt:+system-prompt-service-name+)
  "The three services the tool reads: the tool registry, the engine, and the prompt registry.")

(defun apply-tool-workflow (ctx config)
  "Register the `workflow' tool and its explicit-ask guidance through CTX."
  (let ((prompts (cordis:context-get ctx eikonal.harness.core.system-prompt:+system-prompt-service-name+))
        (tools (cordis:context-get ctx eikonal.harness.core.tools:+tool-runtime-service-name+)))
    (eikonal.harness.core.system-prompt:system-prompt-section
     prompts ctx
     (list :name "tool:workflow"
           :order (eikonal.harness.core.system-prompt:system-prompt-get-section-order prompts :tool-workflow)
           :text (workflow-guidance (getf config :tool-name))))
    (eikonal.harness.core.tools:tool-runtime-register
     tools ctx (workflow-tool-definition ctx config)))
  nil)

(cordis:defplugin-class tool-workflow () ()
  :inject +inject+
  :config #'resolve-tool-workflow-config)

(defmethod cordis:activate ((plugin tool-workflow) scope)
  "Register the model-facing `workflow' tool and its usage guidance.

The tool owns what the model sees and delegates execution to the `workflow-engine' service; the
composition decides which engine implementation provides it."
  (declare (ignore scope))
  (apply-tool-workflow (cordis:lifecycle-plugin-ctx plugin)
                       (cordis:lifecycle-plugin-config plugin)))
