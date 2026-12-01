;;;; index.lisp --- the model-facing `bash' tool
;;;;
;;;; Port of `shell/tool-bash/src/index.ts'.  This is a Consumer of the `ctx.shell'
;;;; capability seam: it validates the model's arguments, resolves the per-call
;;;; sandbox policy, collects the trusted `DSH_*' environment, and either runs one
;;;; command in the foreground or registers a background process handle with
;;;; `ctx.jobs'.
;;;;
;;;; The original's `@deepseek-ai/dsh-tool-pwsh' shares this file's rendering and
;;;; its escalation choreography; that package is not ported (LOG.MD §4.3 records
;;;; the pwsh family as not ported), so nothing here is duplicated on its behalf.
;;;;
;;;; Eight differences from the original:
;;;;
;;;;   A tool definition is a plist and its callbacks are closures
;;;;     `defineTool({…})' becomes DEFINE-TOOL over a plist, the reading every
;;;;     ported tool settled on; the body receives the arguments as a wire object
;;;;     and the execution as a plist.
;;;;   The author schema spec is compiled by DEFINE-TOOL
;;;;     `parameters' and the `oneOf' `output.schema' are the author value-schema
;;;;     DSL here, compiled at definition time.  The two shapes are otherwise
;;;;     identical, so the declared output contract is the same one the original
;;;;     writes.
;;;;   An abort is the pipeline's canonical outcome, not a thrown HarnessError
;;;;     Upstream throws `new HarnessError(\'tool call aborted\', TOOL_ABORTED)' with
;;;;     `name = "AbortError"'.  The port's registry already produces exactly that
;;;;     structured result — `tool-aborted-result' / `tool-aborted-before-dispatch-
;;;;     result' — when it OBSERVES the caller signal aborted, so the body returns
;;;;     without starting work and the pipeline supersedes its placeholder.  See
;;;;     EIKONAL.HARNESS.CORE.TOOLS's header: only the two canonical cancellation results carry
;;;;     the name "AbortError", so throwing a condition here could not reproduce it.
;;;;   `HarnessError' is not imported
;;;;     With the abort outcome owned by the pipeline, nothing in this file builds a
;;;;     structured harness error; the argument and composition refusals are this
;;;;     package's own conditions (see errors.lisp).
;;;;   The escalation approver is an adapter class
;;;;     `escalationApprover' is a structural interface upstream, satisfied by the
;;;;     approval service with no import in either direction.  Common Lisp has no
;;;;     structural typing, so this file defines the ESCALATION-APPROVER subclass
;;;;     EIKONAL.HARNESS.SANDBOX left for it and forwards each request to
;;;;     APPROVAL-SERVICE-REQUEST, the reading EIKONAL.HARNESS.CORE.TOOLS settled on.
;;;;   A service is resolved from the root context
;;;;     `ctx.get(\'jobs\')', `ctx.get(\'approval\')', and `ctx.get(\'sandboxPolicy\')'
;;;;     are read at use time and may be absent; the port reads them from the root
;;;;     context, where a deployment-wide service is visible from every scope —
;;;;     the context EIKONAL.HARNESS.CORE.TOOLS reaches for the same reason.
;;;;   `isAbsolute' is a leading-separator check
;;;;     `path.isAbsolute' is EIKONAL.HARNESS.UTIL.HOME-PATHS:ABSOLUTE-PATH-P, and the join is a
;;;;     literal `\'/\'' because only the POSIX branch is ported, as everywhere else.
;;;;   The `TODO(permissions)' note is not carried
;;;;     Deployment policy lives in `tools/pre-execute' here as it does upstream;
;;;;     the note is a pointer, not behavior, and nothing in this port needs it.
;;;;   `apply' is REGISTER-BASH
;;;;     The original exports an `apply(ctx, config)' function for a programmatic
;;;;     load.  `apply' is CL:APPLY, which the package lock forbids rebinding, so
;;;;     the entry point is REGISTER-BASH; the plugin calls the same function.
;;;;   `backgroundEnabled''s `?? true' fallback is a presence test
;;;;     `config.enableRunInBackground ?? true' falls back only on `undefined', and
;;;;     NIL is also this model's `false', so BACKGROUND-ENABLED asks whether the key
;;;;     is HELD rather than reading it.  The schema declares the same default the
;;;;     original declares, so a real load fills the key; the fallback serves the
;;;;     programmatic `apply(ctx, {})' path.

(in-package #:eikonal.harness.shell.tool-bash)

;;; ---------------------------------------------------------------------------
;;; Names and the configuration
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-name+ "bash"
  :test #'equalp
  :documentation "The model-facing tool name.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +tool-section-name+ "tool:bash"
  :test #'equalp
  :documentation "The prompt section this tool contributes.")

(alexandria:define-constant +tool-section-text+ "Check the [exit code: N] marker on every bash result; investigate failures before moving on."
  :test #'equalp
  :documentation "Cross-call guidance that belongs in the prompt rather than one call's schema prose.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :enable-run-in-background
         (schemastery:schema-default (schemastery:schema-boolean) t)))
  "The plugin's configuration shape.

`:ENABLE-RUN-IN-BACKGROUND' declares the default the original declares — true — so
an omitted key resolves to true and an explicit false is kept as false.")

(defun check-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun background-enabled (config)
  "Whether CONFIG exposes `run_in_background'.

The original writes `config.enableRunInBackground ?? true', which falls back only on
`undefined'.  NIL is also this model's `false', so the fallback is a presence test:
a key the schema resolved is used, and a config that bypassed the schema — the
programmatic `apply(ctx, {})' path — takes the built-in true."
  (if (member :enable-run-in-background config)
      (getf config :enable-run-in-background)
      t))

;;; ---------------------------------------------------------------------------
;;; The model-facing description
;;; ---------------------------------------------------------------------------

(defun bash-description (background-enabled-p escalation-modes)
  "The tool description the model reads, as BACKGROUND-ENABLED-P and
ESCALATION-MODES shape it."
  (let* ((background
           (if background-enabled-p
              (concatenate 'string
                           "Set `run_in_background: true` for long-running commands: "
                           "the call returns a job id immediately; read its output with "
                           "`job_output` and stop it with `job_kill`.")
              "Background execution is not available; long-running commands must finish within the timeout."))
        (base
          (concatenate 'string
                       "Execute a bash command (`bash -c`) and return its stdout/stderr. "
                       "Each call runs in a fresh shell: no state (cwd, variables, functions) "
                       "persists between calls — pass `workdir` instead of using `cd`. "
                       "Non-zero exits are reported as `[exit code: N]`. "
                       "Current harness environment facts are exposed through managed `$"
                       +dsh-env-prefix+ "*` variables; inspect them when needed. "
                       "Commands may run under a file sandbox; a blocked file operation is "
                       "reported as `[sandbox: file access denied under <mode> mode]` — a policy "
                       "denial, not a bug in the command; do not retry another way. "
                       "Long output is truncated to its tail; the full output is saved to a file "
                       "whose path is reported when available. "
                       background)))
    (if (null escalation-modes)
        base
        (concatenate
         'string base
         " Attempting a command the sandbox may deny is safe and expected: run it and read the "
         "marker rather than assuming the denial. When a command is denied and a wider mode would "
         "let it succeed, escalate immediately in the same turn — the one sanctioned exception to a "
         "denial: retry the exact same command once with `sandbox_permissions` (the narrowest wider "
         "mode that suffices) plus a one-sentence `justification`. Do not detour through chat to ask "
         "permission first — the approval prompt raised by that retry is how the user consents. If the "
         "session states approval prompts are disabled, there is no exception: a denial is final — do "
         "not set `sandbox_permissions`. Never escalate speculatively: ground the request in a real "
         "denial — normally the one this command just hit; escalating up front is fine only when this "
         "session already denied the same access. A rejected escalation is final for that command — "
         "stop and explain, never work around it — but it does not forbid attempting or escalating "
         "other commands later."))))

;;; ---------------------------------------------------------------------------
;;; Reading the model's arguments
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  :test #'equalp
  :documentation "The characters a blank command or description is trimmed of, the original's
`trim()'.")

(defun %stated-p (object key)
  "Whether OBJECT states KEY, whether or not its value is NIL."
  (nth-value 1 (json-object-field object key)))

(defun %blank-p (value)
  "Whether VALUE is not a string, or a string holding only whitespace."
  (or (not (stringp value))
      (zerop (length (string-trim +whitespace+ value)))))

(defun %positive-finite-p (value)
  "Whether VALUE is a real greater than zero, with no NaN and no infinity."
  (and (realp value)
       (if (floatp value)
           (and (not (sb-ext:float-nan-p value))
                (not (sb-ext:float-infinity-p value))
                (plusp value))
           (plusp value))))

(defun validate-bash-args (args)
  "Validate the argument value constraints the parameter schema cannot express.

ARGS is the typed argument instance.  Signals INVALID-COMMAND-ERROR,
INVALID-DESCRIPTION-ERROR, or INVALID-TIMEOUT-ERROR; the escalation pairing is the
shared rule VALIDATE-ESCALATION-ARGS enforces."
  (when (%blank-p (bash-args-command args))
    (error 'invalid-command-error))
  (when (%blank-p (bash-args-description args))
    (error 'invalid-description-error))
  (when (and (bash-args-timeout-ms-present-p args)
             (not (%positive-finite-p (bash-args-timeout-ms args))))
    (error 'invalid-timeout-error :value (bash-args-timeout-ms args)))
  (validate-escalation-args (bash-args-sandbox-permissions args)
                            (bash-args-justification args)))

;;; ---------------------------------------------------------------------------
;;; The canonical output object
;;; ---------------------------------------------------------------------------

(defun %mode-name (mode)
  "MODE as the lowercase wire name, whether a keyword or a string."
  (string-downcase (string mode)))

(defun %canonical-output (stream)
  "One captured STREAM projected onto the declared output's object shape."
  (append (list "text" (collected-output-text stream)
                "truncated" (collected-output-truncated stream))
          (let ((spill (collected-output-spill-path stream)))
            (when spill (list "spillPath" spill)))))

(defun %canonical-sandbox (sandbox)
  "One run's sandbox fact projected onto the declared output's object shape.

`:ENFORCEMENT' and `:RUNNER-FAILED' are present only when the executor acquired
them, which is a presence test because NIL is also a legal false."
  (append (list "mode" (%mode-name (shell-sandbox-info-mode sandbox))
                "denied" (shell-sandbox-info-denied sandbox))
          (when (member :enforcement sandbox)
            (list "enforcement" (%mode-name (shell-sandbox-info-enforcement sandbox))))
          (when (member :runner-failed sandbox)
            (list "runnerFailed" (shell-sandbox-info-runner-failed sandbox)))))

(defun canonical-bash-result (result)
  "Detach the executor's RESULT from the seam's types into plain wire data.

`signal' is the terminating signal's uppercase name or the symbol `null';
`exitCode' is the integer or `null'; omitted optional members are absent, exactly
as the original spreads them."
  (append (list "exitCode" (if (shell-run-result-exit-code result)
                               (shell-run-result-exit-code result)
                               'null)
                "signal" (if (shell-run-result-signal result)
                             (string (shell-run-result-signal result))
                             'null)
                "timedOut" (shell-run-result-timed-out result)
                "aborted" (shell-run-result-aborted result)
                "timeoutMs" (shell-run-result-timeout-ms result)
                "stdout" (%canonical-output (shell-run-result-stdout result))
                "stderr" (%canonical-output (shell-run-result-stderr result)))
          (let ((sandbox (shell-run-result-sandbox result)))
            (when sandbox (list "sandbox" (%canonical-sandbox sandbox))))))

;;; ---------------------------------------------------------------------------
;;; Resolving the working directory
;;; ---------------------------------------------------------------------------

(defun resolve-workdir (model-workdir exec policy-workspace-root)
  "Resolve the model's WORKDIR the way the original does.

An explicit workdir wins, made session-workspace-relative when it is relative;
otherwise the session cwd (the resolved sandbox-policy root when there is one) is
used, leaving the executor to apply its own default when there is neither."
  (let* ((agent (execution-agent exec))
         (header-cwd (and agent (session-header-cwd (session-header (agent-session agent)))))
         (session-cwd (or policy-workspace-root header-cwd)))
    (cond ((null model-workdir) session-cwd)
          ((and session-cwd (not (absolute-path-p model-workdir)))
           (concatenate 'string session-cwd "/" model-workdir))
          (t model-workdir))))

;;; ---------------------------------------------------------------------------
;;; The escalation choreography's approval channel
;;; ---------------------------------------------------------------------------

(defclass %approval-adapter (escalation-approver)
  ((service :initarg :service :reader %approval-adapter-service))
  (:documentation
   "The ESCALATION-APPROVER an approval service satisfies structurally upstream.

The class carries no state of its own beyond the wrapped service; each request is
forwarded to the approval seam's own request path, so the audit pair and the policy
gate stay in one owner."))

(defmethod escalation-approver-request ((adapter %approval-adapter) request)
  "Forward one escalation approval request to the wrapped approval service."
  (approval-service-request (%approval-adapter-service adapter) request))

(defun %wire-mode (mode)
  "The wire mode string MODE as the keyword the sandbox vocabulary uses."
  (intern (string-upcase mode) :keyword))

(defun %resolve-sandbox-policy (sandbox-policy exec)
  "The complete standing policy for EXEC, or NIL when nothing confines."
  (when sandbox-policy
    (let ((agent (execution-agent exec)))
      (sandbox-policy-resolve sandbox-policy
                              (if agent (list :session (agent-session agent)) '())))))

(defun %approve-escalation (ctx escalation-modes mode justification exec standing-policy)
  "Resolve a sandbox-escalation request BEFORE anything executes.

Only the composition guard and the approval ingredients live here: the shared
fail-closed sequence (strict widening, channel resolution, outcome mapping) is
APPROVE-ESCALATION's."
  (when (null escalation-modes)
    (error 'escalation-unavailable-error))
  (let ((approval (cordis:context-get (cordis:context-root ctx) +approval-service-name+)))
    (approve-escalation
     (list :requested-mode (%wire-mode mode)
           :justification justification
           :effective-mode (getf standing-policy :mode)
           :subject "command")
     (list :approver (and approval (make-instance '%approval-adapter :service approval))
           :agent (execution-agent exec)
           :call-id (execution-call-id exec)
           :tool-name +tool-name+
           :signal (execution-signal exec)))))

(defun %with-mode (policy mode)
  "POLICY with its `:MODE' replaced by MODE, keeping every other member."
  (list* :mode mode (loop for (key value) on policy by #'cddr
                          unless (eq key :mode) append (list key value))))

;;; ---------------------------------------------------------------------------
;;; UI presentation
;;; ---------------------------------------------------------------------------

(defun %present-call (args)
  "Present one pending call: a terminal card, or a generic card for a background
start whose command is the title and whose description is content."
  (if (eql t (%wire args "run_in_background"))
      (list :card :generic
            :title (%wire args "command")
            :kind :execute
            :raw-input (%wire args "command")
            :content (vector (list :type :text :text (%wire args "description"))))
      (append (list :card :terminal
                    :title (%wire args "command")
                    :description (%wire args "description"))
              (when (%stated-p args "workdir")
                (list :cwd (%wire args "workdir"))))))

(defun %strip-trailing-newlines (text)
  "TEXT without its trailing newlines, the original's `replace(/\\n+$/, \'\')'."
  (string-right-trim (list #\Newline) text))

(defun %present-result (args result)
  "Present one completed call.

A single text block is required; a background acknowledgement, an error, or a
result whose content is not exactly one text block is presented as generic fenced
output with no exit pill.  Otherwise the exit marker becomes the terminal card's
exit pill, so it leaves the output body."
  (let ((content (getf result :content)))
    (when (and content (= 1 (length content)))
      (let ((block (aref content 0)))
        (when (eq :text (getf block :type))
          (let ((raw (getf block :text)))
            (if (or (eql t (%wire args "run_in_background"))
                    (getf result :is-error))
                (list :card :generic
                      :content (vector (list :type :text
                                             :text (format nil "```console~%~a~%```"
                                                           (%strip-trailing-newlines raw)))))
                (let ((parsed (parse-exit-status raw)))
                  (list* :card :terminal
                         :output (parsed-exit-status-body parsed)
                         (if (parsed-exit-status-signal parsed)
                             (list :signal (parsed-exit-status-signal parsed))
                             (list :exit-code (parsed-exit-status-exit-code parsed))))))))))))

;;; ---------------------------------------------------------------------------
;;; The tool body
;;; ---------------------------------------------------------------------------

(defun %background-request (ctx shell escalation-modes request command exec)
  "Register the background process handle for COMMAND and answer its acknowledgement."
  (let ((jobs (cordis:context-get (cordis:context-root ctx) +jobs-service-name+)))
    (unless jobs
      (error 'jobs-unavailable-error))
    (if (abort-signal-aborted-p (execution-signal exec))
        ;; The caller owns cancellation until the registry commits ownership; the
        ;; pipeline's canonical ABORTED result supersedes this placeholder.
        (list "kind" "background" "jobId" "")
        (let ((owner (execution-agent exec)))
          (let ((id (job-registry-start
                     jobs
                     (append (list :kind "bash" :label command)
                             (when owner (list :owner owner))
                             (list :run
                                   (lambda ()
                                     (process-job
                                      (lambda (signal)
                                        (shell-start shell
                                                     (shell-resolve
                                                      shell
                                                      (append request (list :signal signal)))))
                                      (lambda (process)
                                        (render-process-read (shell-process-read-output process)
                                                             (shell-process-sandbox process)
                                                             escalation-modes)))))))))
            (list "kind" "background" "jobId" id))))))

(defun %execute (ctx config shell background-enabled-p escalation-modes sandbox-policy
                 args exec)
  "The `bash' body: validate, resolve the policy, and run or register."
  (declare (ignore config))
  (validate-bash-args args)
  (let* ((standing-policy (%resolve-sandbox-policy sandbox-policy exec))
         (approved-mode (when (and (bash-args-sandbox-permissions-present-p args)
                                   (bash-args-justification-present-p args))
                          (%approve-escalation ctx escalation-modes
                                               (bash-args-sandbox-permissions args)
                                               (bash-args-justification args)
                                               exec standing-policy)))
         (policy (if approved-mode
                     (%with-mode standing-policy approved-mode)
                     standing-policy))
         (workdir (resolve-workdir (bash-args-workdir args) exec
                                   (and standing-policy (getf standing-policy :workspace-root))))
         (dsh-env (shell-env-registry-collect
                   (cordis:context-get (cordis:context-root ctx) +shell-env-service-name+)
                   ;; The env registry is a seam below the tool layer; it reads
                   ;; the execution's wire shape, and this is the one conversion.
                   (execution-to-plist exec)))
         (request (append (list :command (bash-args-command args))
                          (when workdir (list :workdir workdir))
                          (when (bash-args-timeout-ms-present-p args)
                            (list :timeout-ms (bash-args-timeout-ms args)))
                          (list :dsh-env dsh-env)
                          (when policy (list :sandbox-policy policy)))))
    (if (eql t (bash-args-run-in-background args))
        (progn
          (unless background-enabled-p
            (error 'run-in-background-disabled-error))
          (%background-request ctx shell escalation-modes request
                               (bash-args-command args) exec))
        (let ((result (shell-run shell (shell-resolve
                                        shell
                                        (append request (list :signal (execution-signal exec)))))))
          (list* "kind" "foreground" (canonical-bash-result result))))))

;;; ---------------------------------------------------------------------------
;;; The definition
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +command-parameter-description+ "The bash command to execute."
  :test #'equalp
  :documentation "What the `command' parameter is described as, verbatim.")

(defparameter +description-parameter-description+
  (concatenate 'string
               "Clear, concise description of what this command does in active voice, "
               "5-10 words (shown in the UI). Examples: \"ls\" → \"List files in current directory\"; "
               "\"git status\" → \"Show working tree status\"; \"npm install\" → \"Install package dependencies\".")
  "What the `description' parameter is described as, verbatim.")

(defun %parameters-spec (background-enabled-p escalation-modes)
  "The `bash' parameter map, as the author value-schema DSL spells it."
  (append
   (list "command" (list "type" "string" "required" t
                         "description" +command-parameter-description+)
         "description" (list "type" "string" "required" t
                             "description" +description-parameter-description+)
         "timeoutMs" (list "type" "number"
                           "description" "Timeout in milliseconds. The executor applies its configured default and cap, and kills the command on expiry.")
         "workdir" (list "type" "string"
                         "description" "Working directory for this command. Defaults to the session workspace; a relative path is resolved against it."))
   (when background-enabled-p
     (list "run_in_background"
           (list "type" "boolean"
                 "description" "Run in the background and return a job id immediately (collect with job_output, stop with job_kill). No timeout applies.")))
   (when escalation-modes
     (list "sandbox_permissions"
           (list "type" "string"
                 "enum" (modes-names escalation-modes)
                 "description" "The wider sandbox mode this command needs. Only valid as a one-shot retry of a command the sandbox just denied; requires justification and user approval.")
           "justification"
           (list "type" "string"
                 "description" "Required with sandbox_permissions: one sentence for the user explaining why this exact command needs the wider access.")))))

(defun %output-schema-spec ()
  "The `bash' output contract, as the author value-schema DSL spells it.

One `oneOf' of the background-handle object and the foreground-result object, each
closed, so the canonical value is exactly one of the two shapes."
  (list
   "oneOf"
   (vector
    (list "type" "object" "additionalProperties" nil
          "properties"
          (list "kind" (list "type" "string" "required" t "const" "background")
                "jobId" (list "type" "string" "required" t)))
    (list "type" "object" "additionalProperties" nil
          "properties"
          (list "kind" (list "type" "string" "required" t "const" "foreground")
                "exitCode" (list "required" t
                                 "oneOf" (vector (list "type" "integer") (list "type" "null")))
                "signal" (list "required" t
                               "oneOf" (vector (list "type" "string") (list "type" "null")))
                "timedOut" (list "type" "boolean" "required" t)
                "aborted" (list "type" "boolean" "required" t)
                "timeoutMs" (list "type" "number" "required" t)
                "stdout" (list "type" "object" "additionalProperties" nil "required" t
                               "properties"
                               (list "text" (list "type" "string" "required" t)
                                     "truncated" (list "type" "boolean" "required" t)
                                     "spillPath" (list "type" "string")))
                "stderr" (list "type" "object" "additionalProperties" nil "required" t
                               "properties"
                               (list "text" (list "type" "string" "required" t)
                                     "truncated" (list "type" "boolean" "required" t)
                                     "spillPath" (list "type" "string")))
                "sandbox" (list "type" "object" "additionalProperties" nil
                                "properties"
                                (list "mode" (list "type" "string" "required" t)
                                      "denied" (list "type" "boolean" "required" t)
                                      "enforcement" (list "type" "string")
                                      "runnerFailed" (list "type" "boolean"))))))))

(define-tool bash
    (:name +tool-name+
     :slots ((ctx) (config) (shell) (background-enabled-p) (escalation-modes)
             (sandbox-policy)))
  ((command string :required t
            :description "The bash command to execute.")
   (description string :required t
                :description "Clear, concise description of what this command does in active voice.")
   (timeout-ms number :wire "timeoutMs"
              :description "Timeout in milliseconds.")
   (workdir string
            :description "Working directory for this command.")
   (run-in-background boolean :wire "run_in_background"
                      :description "Run in the background and return a job id immediately.")
   (sandbox-permissions string :wire "sandbox_permissions"
                        :description "The wider sandbox mode this command needs.")
   (justification string
                  :description "Required with sandbox_permissions."))
  (%execute (bash-tool-ctx tool)
            (bash-tool-config tool)
            (bash-tool-shell tool)
            (bash-tool-background-enabled-p tool)
            (bash-tool-escalation-modes tool)
            (bash-tool-sandbox-policy tool)
            args exec))

(defun bash-tool (ctx config)
  "Build the live `bash' tool for the composition under CTX.

The mounted executor's sandbox mode decides whether the escalation fields are
advertised; a confining executor without the shared sandbox-policy resolver fails
the load, because the tool resolves the per-call policy the executor advertises.
The static DEFINE-TOOL form above owns the args class and the body; the
configuration-dependent description and parameter map are constructor overrides."
  (let* ((shell (cordis:context-get ctx +shell-service-name+))
         (background-enabled-p (background-enabled config))
         (default-mode (shell-sandbox-mode shell))
         (escalation-modes (if default-mode +escalation-targets+ '()))
         (sandbox-policy (and default-mode
                              (cordis:context-get (cordis:context-root ctx)
                                                  +sandbox-policy-service-name+))))
    (when (and default-mode (null sandbox-policy))
      (error 'sandbox-policy-missing-error))
    (make-bash-tool
     :ctx ctx
     :config config
     :shell shell
     :background-enabled-p background-enabled-p
     :escalation-modes escalation-modes
     :sandbox-policy sandbox-policy
     :description (bash-description background-enabled-p escalation-modes)
     :parameters (%parameters-spec background-enabled-p escalation-modes)
     :output (list :schema (%output-schema-spec)
                   :render (lambda (args value)
                             (declare (ignore args))
                             (vector
                              (list :type :text
                                    :text (if (equal "background" (%wire value "kind"))
                                              (format nil "started background job ~a"
                                                      (%wire value "jobId"))
                                              (render-result value escalation-modes))))))
     :present-call #'%present-call
     :present-result #'%present-result)))

(defun bash-tool-definition (ctx config)
  "Build the registry-ready `bash' definition for the composition under CTX."
  (tool-definition-plist (bash-tool ctx config)))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun register-bash (ctx config)
  "Register the `bash' tool and its guidance section through CTX.

Answers the definition, which the plugin's fiber owns."
  (let ((prompts (cordis:context-get ctx +system-prompt-service-name+)))
    (system-prompt-section prompts ctx
                           (list :name +tool-section-name+
                                 :order (system-prompt-get-section-order prompts :tool-bash)
                                 :text +tool-section-text+)))
  (let* ((tool (bash-tool ctx config))
         (definition (tool-definition-plist tool)))
    (tool-runtime-register (cordis:context-get ctx +tool-runtime-service-name+)
                           ctx definition)
    definition))

(cordis:defplugin-class tool-bash () ()
  :inject (list +tool-runtime-service-name+
                +shell-service-name+
                +system-prompt-service-name+
                +shell-env-service-name+)
  :config #'check-config)

(defmethod cordis:activate ((plugin tool-bash) scope)
  "Load the bash tool plugin: register the `ctx.tools' `bash' tool.

CONFIG is the deployment configuration, already validated and defaulted by the
schema."
  (declare (ignore scope))
  (register-bash (cordis:lifecycle-plugin-ctx plugin)
                 (cordis:lifecycle-plugin-config plugin)))
