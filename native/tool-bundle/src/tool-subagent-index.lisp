;;;; index.lisp --- model-facing delegation through one configured provider
;;;;
;;;; Port of `tool-subagent/src/index.ts'.
;;;;
;;;; One configured `ctx.subagents' provider becomes one model-facing tool.
;;;; Provider lifecycle decides whether the tool is registered at all and which
;;;; conversation wording its schema uses; a foreground call always disposes the
;;;; run after collection.  The background policy is this plugin's configuration:
;;;; a one-shot call owns a plain job, while a continuable call goes through
;;;; `startContinuable' and answers the durable child id.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The policy comes from the Host settings service, not from a global
;;;;     `ctx.get('subagentModelSelection')' is the `subagent-model-selection'
;;;;     service this system's own plugin provides; a composition that asks for
;;;;     `modelSelection' without it is refused at load, because asking for
;;;;     the setting means its Sessions are to offer selection.  A direct Agent
;;;;     setup passes its Session to APPLY-TOOL-SUBAGENT and gets one definition;
;;;;     a standing composition installs one per Agent its preset scope composes.
;;;;   `toolFilter' is validated here, not by the config schema
;;;;     Upstream declares an object of two arrays.  The schema library gives an array
;;;;     the empty-array default, so a declared `allow' would materialize as `[]'
;;;;     on an omitted filter — and an empty allow-list denies every tool.  The
;;;;     port states the member as `schema-any' and validates and normalizes the
;;;;     shape in RESOLVE-TOOL-FILTER, which is where the original's "configured
;;;;     but names neither" refusal lives too.
;;;;   The provider lifecycle is observed through the seam's events
;;;;     `ctx.on('subagent/provider-added')' is `subagent/provider-added' and
;;;;     `provider-removed' likewise; the port's event bus keys by name, so the
;;;;     spelling here cannot split one event into several.
;;;;   A background one-shot task runs on a thread and settles a completion
;;;;     The original returns a `Task' whose `done' is a promise.  The port's job
;;;;     seam takes synchronous hooks, so the starter owns a `job-completion' and
;;;;     a worker thread drives it — the same adaptation TOOL-BASH's background
;;;;     process makes.
;;;;   A composed Agent's scope is parented explicitly
;;;;     The standing composition decides which Agents it owns by their scope
;;;;     chain, and this port's chain is the explicit parent table rather than the
;;;;     context tree it also exposes through `scope-of'.  A composition that owns
;;;;     an Agent's scope therefore states that parentage (BIND-SCOPE-PARENT),
;;;;     which is what a preset composition does when it scopes the Agents it
;;;;     creates.
;;;;   Termination is checked with an ordinary error
;;;;     `signal.throwIfAborted()' has no counterpart in this port's signal (see
;;;;     eikonal.harness.util.timeout/signal.lisp); the caller raises the signal's own reason,
;;;;     which for a model-facing tool is a refused call either way.

(in-package #:eikonal.harness.native.tool-subagent)

(alexandria:define-constant +default-tool-name+ "subagent"
  :test #'equalp
  :documentation "The model-facing tool name a definition uses unless the deployment names one.")

(alexandria:define-constant +max-safe-integer+ 9007199254740991
  :test #'equalp
  :documentation "The largest integer JSON carries without loss, the original's bound on maxTokens.")

(alexandria:define-constant +default-background-mode+ "one-shot"
  :test #'equalp
  :documentation "The shipped background policy: a call waits for its result unless it asks not to.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defun %non-empty-string-p (value)
  "Whether VALUE is a string with at least one character."
  (and (stringp value) (plusp (length value))))

(deftype non-empty-string ()
  '(satisfies %non-empty-string-p))

(defun %optional-non-empty-string-p (value)
  "Whether VALUE is NIL or a non-empty string."
  (or (null value) (%non-empty-string-p value)))

(deftype optional-non-empty-string ()
  '(satisfies %optional-non-empty-string-p))

(defun %optional-non-empty-string-roots-p (value)
  "Whether VALUE is NIL or a list or vector of non-empty strings."
  (or (null value)
      (and (or (listp value) (vectorp value))
           (every #'%non-empty-string-p value))))

(deftype optional-non-empty-string-roots ()
  '(satisfies %optional-non-empty-string-roots-p))

(defun %optional-agent-options-p (value)
  "Whether VALUE is NIL or a child-option plist of adapter-scalar members."
  (or (null value)
      (and (listp value)
           (or (not (member :provider value)) (stringp (getf value :provider)))
           (or (not (member :model value)) (stringp (getf value :model)))
           (or (not (member :reasoning-effort value))
               (%non-empty-string-p (getf value :reasoning-effort)))
           (or (not (member :max-tokens value))
               (let ((tokens (getf value :max-tokens)))
                 (and (integerp tokens)
                      (<= 1 tokens)
                      (<= tokens +max-safe-integer+)))))))

(deftype optional-agent-options ()
  '(satisfies %optional-agent-options-p))

(defun %optional-max-depth-p (value)
  "Whether VALUE is NIL, a non-negative integer, or `provider-managed'."
  (or (null value)
      (and (integerp value) (not (minusp value)))
      (equal value "provider-managed")))

(deftype optional-max-depth ()
  '(satisfies %optional-max-depth-p))

(defconfig tool-subagent-config
  ((provider
    :type non-empty-string :required t
    :documentation "The subagent provider the tool delegates to.")
   (tool-name
    :type :string :default "subagent"
    :documentation "The model-facing tool name a definition uses.")
   (model-selection
    :type :boolean :default nil
    :documentation "Whether the delegation offers model selection.")
   (enable-run-in-background
    :type :boolean :default t
    :documentation "Whether the `run_in_background' parameter is advertised.")
   (background-mode
    :type (:member "one-shot" "continuable") :default "one-shot"
    :documentation "The shipped background policy.")
   ;; Agent composition is selected as a preset now: persona and tool-filter
   ;; moved into preset rows, which `agentPreset' names.
   (agent-options
    :type optional-agent-options :default nil
    :documentation "The child's default adapter options, or NIL for none.")
   (agent-preset
    :type optional-non-empty-string :default nil
    :documentation "The Agent Preset the child composes, or NIL to inherit.")
   (allowed-agent-presets
    :type optional-non-empty-string-roots :default nil
    :documentation "The Advertised Agent Preset choices, or NIL for none.")
   (max-depth
    :type optional-max-depth :default nil
    :documentation
    "The recursion budget: a non-negative integer, `provider-managed', or NIL.")))

(defun resolve-tool-subagent-config (configuration)
  "Answer the deployment plist the delegation entry points read from CONFIGURATION.

The defconfig has already applied the defaults and refused the removed
`persona' and `toolFilter' fields.  The optional members are omitted when the
deployment states none, which is the shape the readers inspect."
  (let ((agent-options (tool-subagent-config-agent-options configuration))
        (agent-preset (tool-subagent-config-agent-preset configuration))
        (allowed (tool-subagent-config-allowed-agent-presets configuration))
        (max-depth (tool-subagent-config-max-depth configuration)))
    (append
     (list :provider (tool-subagent-config-provider configuration)
           :tool-name (tool-subagent-config-tool-name configuration)
           :model-selection
           (tool-subagent-config-model-selection configuration)
           :enable-run-in-background
           (tool-subagent-config-enable-run-in-background configuration)
           :background-mode
           (tool-subagent-config-background-mode configuration))
     (when agent-options (list :agent-options agent-options))
     (when agent-preset (list :agent-preset agent-preset))
     (when allowed (list :allowed-agent-presets allowed))
     (when max-depth (list :max-depth max-depth)))))

(defun tool-name (config)
  "The model-facing tool name CONFIG states, or the default."
  (or (getf config :tool-name) +default-tool-name+))

(defun background-enabled-p (config)
  "Whether CONFIG exposes `run_in_background'.

The original writes `config.enableRunInBackground ?? true', which falls back only on
`undefined'.  NIL is also this model's `false', so the fallback is a presence test:
a key the schema resolved is used, and a config that bypassed the schema — the
programmatic `apply(ctx, {})' path — takes the built-in true."
  (if (member :enable-run-in-background config)
      (and (getf config :enable-run-in-background) t)
      t))

(defun continuable-mode-p (config)
  "Whether CONFIG's background policy is `continuable'.

Read with EQUAL, not STRING=: a config that bypassed the schema has no
`:BACKGROUND-MODE' at all, and that omission means the one-shot default."
  (equal "continuable" (getf config :background-mode)))

(defun configured-max-depth (config)
  "CONFIG's depth policy as the seam states it: a number, `:PROVIDER-MANAGED', or NIL.

The configuration carries the marker as the string a deployment writes;
SUBAGENT-RUNTIME-RESOLVE-MAX-DEPTH reads the keyword, and the two are the same
decision."
  (let ((value (getf config :max-depth)))
    (if (stringp value) :provider-managed value)))

(defun resolve-tool-filter (config)
  "The child tool restriction CONFIG states, normalized, or NIL when it states none.

Presence is asked of the configuration plist, not of the value: a stated `{}'
reaches this function as NIL and must be refused, while an omitted key is a tool
instance with no filter.  A stated member is a vector of global tool names."
  (unless (member :tool-filter config)
    (return-from resolve-tool-filter nil))
  (let* ((raw (getf config :tool-filter))
         (allow-stated (and (consp raw) (member :allow raw) t))
         (deny-stated (and (consp raw) (member :deny raw) t)))
    (unless (or allow-stated deny-stated)
      (error (concatenate 'string
                          "tool-subagent: `toolFilter` is configured but names neither "
                          "`allow` nor `deny` — remove the key or fill the filter")))
    (let ((allow (and allow-stated (getf raw :allow)))
          (deny (and deny-stated (getf raw :deny))))
      (dolist (pair (list (cons "allow" allow) (cons "deny" deny)))
        (let ((value (cdr pair)))
          (when (and value (not (and (vectorp value) (every #'stringp value))))
            (error "tool-subagent: `toolFilter.~a` must be an array of tool names" (car pair)))))
      (append (when allow-stated (list :allow allow))
              (when deny-stated (list :deny deny))))))

;;; ---------------------------------------------------------------------------
;;; One run's outcome
;;; ---------------------------------------------------------------------------

(defun output-value-text (values)
  "The text blocks of canonical JSON block array VALUES, joined.

Only a text block is read, and only one whose text is a string: the value crossed
the tool-output boundary, so nothing about it may be assumed."
  (with-output-to-string (out)
    (loop for value across (coerce values 'vector)
          when (and (consp value)
                    (eq :text (content-block-type value))
                    (stringp (content-block-text value)))
            do (write-string (content-block-text value) out))))

(defun stop-reason-error (result)
  "The failure text RESULT's stop reason implies, or NIL when it completed cleanly.

Every reason outside the closed vocabulary is a failure too: a backend may add
one, and reporting partial output as success would be worse than naming it.
Answers a lowercase spelling, which is what the original's `String(reason)' is."
  (case (subagent-result-stop-reason result)
    (:completed nil)
    (:aborted "subagent run was cancelled")
    (:error "subagent run failed")
    (:max-tokens "subagent run hit its token limit before finishing")
    (:refusal "subagent declined the task")
    (t (format nil "subagent run ended abnormally (~a)"
               (let ((reason (subagent-result-stop-reason result)))
                 (if (symbolp reason)
                     (string-downcase (symbol-name reason))
                     reason))))))

(defun stop-reason-code (reason)
  "The stable code a RESULT's stop REASON projects into the tool result.

The sentence alone made the parent model guess whether a child was cancelled,
hit its token ceiling, or refused; the code is the routable half."
  (case reason
    (:aborted "SUBAGENT_ABORTED")
    (:error "SUBAGENT_FAILED")
    (:max-tokens "SUBAGENT_MAX_TOKENS")
    (:refusal "SUBAGENT_REFUSAL")
    (t "SUBAGENT_ABNORMAL")))

(defun with-diagnostic-and-partial-text (error result)
  "Append RESULT's provider diagnostic and preserved partial answer to ERROR.

The two stay labelled and separate from each other: the diagnostic is the
provider's own failure detail, and the partial text is what the child had already
said."
  (let* ((diagnostic (if (subagent-result-diagnostic-p result)
                         (format nil "~%Diagnostic: ~a" (subagent-result-diagnostic result))
                         ""))
         (text (output-value-text (subagent-result-output result)))
         (partial (if (zerop (length text))
                      ""
                      (format nil "~%Partial output before the run ended:~%~a" text))))
    (concatenate 'string error diagnostic partial)))

(defun %foreground-execution (run)
  "Collect RUN's result as the foreground tool value, or raise its failure."
  (multiple-value-bind (result result-error) (job-completion-await (subagent-run-result run))
    (if result-error
        (error result-error)
        (let ((stop-error (stop-reason-error result)))
          (if stop-error
              ;; The registry converts this to isError; partial output is not
              ;; success, but the preserved partial answer still reaches the parent.
              ;; The harness-error base carries the machine code into the result's
              ;; `:error :info :code', which a message alone could not.
              (error 'eikonal.harness.native.llm:harness.error
                     :message (with-diagnostic-and-partial-text stop-error result)
                     :code (stop-reason-code (subagent-result-stop-reason result)))
              (list "kind" "foreground"
                    "runId" (subagent-run-run-id run)
                    ;; Content blocks already cross durable JSON boundaries
                    ;; elsewhere; the registry performs the authoritative snapshot.
                    "output" (subagent-result-output result)))))))

(defun settle-foreground-run (run)
  "Collect and release one foreground RUN without letting disposal replace an
independent result failure.

Both failures survive when both happen, because the caller has to know the run
failed AND that its resources may still be held."
  (let ((value nil)
        (execution-error nil))
    (handler-case (setf value (%foreground-execution run))
      (error (condition) (setf execution-error condition)))
    (let ((disposal-error (handler-case (progn (funcall (subagent-run-dispose run)) nil)
                            (error (condition) condition))))
      (cond ((and execution-error disposal-error)
             (error "subagent run failed: ~a; dispose failed: ~a"
                    execution-error disposal-error))
            (execution-error (error execution-error))
            (disposal-error (error disposal-error))
            (t value)))))

;;; ---------------------------------------------------------------------------
;;; Wording and scheduling
;;; ---------------------------------------------------------------------------

(defun provider-wording (inherits-conversation-p)
  "The tool description and `prompt' description for one provider's inheritance.

A fresh child needs a standalone prompt; a forked child already sees the
conversation's completed turns, so telling the model to restate everything — or
that the child cannot see the conversation — would be false for a fork.
INHERITS-CONVERSATION-P says nothing about tool, service, scope, or authority
inheritance."
  (if inherits-conversation-p
      (list :description
            (concatenate
             'string
             "Delegate a task to a subagent that inherits this conversation: a child agent seeded with all "
             "completed turns so far (it does not see the current in-flight turn). Use this when the subtask "
             "builds on this conversation's context — a follow-up analysis, "
             "a review, a continuation — without consuming this conversation's context for the work itself. "
             "You receive its result, not its intermediate steps.")
            :prompt-description
            (concatenate
             'string
             "The task for the subagent. It already sees this conversation's completed turns, so build on them "
             "freely and state only what is new."))
      (list :description
            (concatenate
             'string
             "Delegate a self-contained task to a subagent (a separate agent that works in its own context) "
             "to offload focused, independent work — research, a scoped "
             "implementation, an analysis — so it does not consume this conversation's context. The subagent "
             "returns its result, not its intermediate steps. Give it a "
             "complete, standalone prompt: it does not see this conversation.")
            :prompt-description
            (concatenate
             'string
             "The complete, self-contained task for the subagent. It does not share this "
             "conversation's context, so include everything it needs."))))

(defun resolve-delegation-run (arguments background-enabled continuation-mode)
  "Resolve the model's optional scheduling request into one execution route.

`run_in_background' is read by presence, because an explicit `false' and an
omitted field differ: only the omission takes the policy's default.  A definition
without the parameter refuses a forced background call here as well as in its
schema, since the validator permits undeclared keys."
  (multiple-value-bind (requested present) (json-object-field arguments "run_in_background")
    (if (not background-enabled)
        (progn
          (when (and present (eq t requested))
            (error (concatenate
                    'string
                    "run_in_background is disabled for this tool instance "
                    "(enableRunInBackground: false)")))
          (list :run-in-background nil))
        ;; Continuable work is independently scheduled unless the caller
        ;; explicitly needs the result before its next action.  One-shot policy
        ;; keeps its foreground default because its background result requires job
        ;; collection.
        (list :run-in-background (if present (and requested t) (and continuation-mode t))))))

;;; ---------------------------------------------------------------------------
;;; Context and cancellation helpers
;;; ---------------------------------------------------------------------------

(defun %throw-if-aborted (signal)
  "Raise SIGNAL's reason when it has aborted, the original's `throwIfAborted'."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition) (error reason) (error "~a" reason)))))

(defun %background-subagent-run (subagents provider request)
  "Adapt one synchronous subagent start into the hooks a background job owns.

Answers `(:CANCEL FN :DONE COMPLETION)'.  The job owns its own cancellation signal,
because the parent's call signal must not stop a background child, and the child
session owns intermediate detail, so there is no output reader.  A start that
throws settles `killed' when cancellation arrived and `failed' otherwise; a run
that started settles through SETTLE-RUN, whose own failure folding already keeps a
cleanup failure from reading as a clean kill."
  (let ((cancel-signal (make-abort-signal))
        (done (make-job-completion)))
    (eikonal.harness.threads:make-thread
     (lambda ()
       (handler-case
           (job-completion-settle
            done
            (settle-run
             (subagent-runtime-start subagents provider
                                     (append request (list :signal cancel-signal)))))
         (error (condition)
           (job-completion-settle done
                                  (if (abort-signal-aborted-p cancel-signal)
                                      (list :status :killed)
                                      (list :status :failed
                                            :detail (princ-to-string condition)))))))
     :name "tool-subagent background task")
    (list :cancel (lambda (&optional reason)
                    (abort-signal-abort cancel-signal
                                        (or reason "background subagent task killed")))
          :done done)))

;;; ---------------------------------------------------------------------------
;;; The tool
;;; ---------------------------------------------------------------------------

(defun %output-schema ()
  "The delegation tool's output: one exact-one union over the three outcomes."
  (list "oneOf"
        (vector (list "type" "object" "additionalProperties" nil
                      "properties" (list "kind" (list "type" "string" "required" t
                                                      "const" "background")
                                         "jobId" (list "type" "string" "required" t)))
                (list "type" "object" "additionalProperties" nil
                      "properties" (list "kind" (list "type" "string" "required" t
                                                      "const" "continuable")
                                         "subagentId" (list "type" "string" "required" t)))
                (list "type" "object" "additionalProperties" nil
                      "properties" (list "kind" (list "type" "string" "required" t
                                                      "const" "foreground")
                                         "runId" (list "type" "string" "required" t)
                                         "output" (list "type" "array" "required" t
                                                        "items" (list "type" "json")))))))

(defun %output-render (arguments value)
  "The model-facing text for one delegation outcome."
  (declare (ignore arguments))
  (let ((kind (json-object-field value "kind")))
    (vector (list :type :text
                  :text (cond ((equal kind "background")
                               (format nil "started background subagent job ~a"
                                       (json-object-field value "jobId")))
                              ((equal kind "continuable")
                               (format nil "started subagent ~a"
                                       (json-object-field value "subagentId")))
                              (t (output-value-text (json-object-field value "output"))))))))

(defun %selection-description (route-defaults-p)
  "The optional child-route paragraph, worded for how a missing route resolves."
  (if route-defaults-p
      (concatenate
       'string
       " Child LLM selection is optional. Omit `provider`, `model`, and `reasoning_effort` to use configured "
       "child defaults and this provider's route defaults. Supply `provider` and `model` together after using "
       "`list_subagent_models` to inspect advertised routes and efforts. Changing the effective route without "
       "naming an effort uses the selected model's default effort.")
      (concatenate
       'string
       " Child LLM selection is optional. Omit `provider`, `model`, and `reasoning_effort` to use configured "
       "child defaults and inherit compatible missing values from the parent Agent. Supply `provider` and "
       "`model` together after using `list_subagent_models` to inspect advertised routes and efforts. Changing "
       "the effective route without naming an effort uses the selected model's default effort.")))

(defun %tool-description (wording config provider route-defaults policy)
  "The description the model reads for one mounted definition.

POLICY present means this Session may select the child route, which adds the
selection paragraph — and, for an inheriting provider, the warning that a changed
route can prevent provider-side reuse of the inherited prefix."
  (let* ((background-enabled (background-enabled-p config))
         (continuation-mode (continuable-mode-p config))
         (selection (if (null policy)
                        ""
                        (concatenate 'string
                                     (%selection-description (and route-defaults t))
                                     (if (subagent-provider-inherits-parent-context-p provider)
                                         (concatenate
                                          'string
                                          " Changing the route can prevent provider-side reuse of the inherited "
                                          "conversation prefix.")
                                         "")))))
    (concatenate
     'string
     (getf wording :description)
     (if background-enabled
         (if continuation-mode
             (concatenate
              'string
              " This tool runs in the background by default, immediately returns a durable subagent id, and keeps "
              "the child conversation available for later turns. When that run settles, the runtime sends the "
              "parent a notice containing its outcome and any final assistant message; `send_message` steers the "
              "child's nearest step while it is running and starts a turn while it is idle. Set "
              "`run_in_background: false` only when your next action depends on receiving the result.")
             (concatenate
              'string
              " This call waits for the result by default. Set `run_in_background: true` to return a job id; "
              "collect with `job_output` and stop with `job_kill`."))
         " This call waits for the subagent and returns its result.")
     selection)))

(defun %tool-parameters (wording config route-defaults policy &key preset-selection)
  "The delegation tool's argument declaration for one mounted definition."
  (let* ((background-enabled (background-enabled-p config))
         (continuation-mode (continuable-mode-p config))
         (selection (and policy t))
         (parameters
           (list "description"
                 (list "type" "string" "required" t
                       "description" "A short (3-5 word) description of the delegated task, for display.")
                 "prompt"
                 (list "type" "string" "required" t
                       "description" (getf wording :prompt-description)))))
    (when selection
      (setf parameters
            (append parameters
                    (list "provider"
                          (list "type" "string"
                                "description"
                                (if route-defaults
                                    (concatenate
                                     'string
                                     "LLM provider route for the child. Supply together with model; omit both to "
                                     "use configured child defaults or this provider's route defaults.")
                                    (concatenate
                                     'string
                                     "LLM provider route for the child. Supply together with model; omit both to "
                                     "use configured child defaults or inherit the parent route.")))
                          "model"
                          (list "type" "string"
                                "description"
                                (if route-defaults
                                    (concatenate
                                     'string
                                     "Model id interpreted by provider. Supply together with provider; omit both to "
                                     "use configured child defaults or this provider's route defaults.")
                                    (concatenate
                                     'string
                                     "Model id interpreted by provider. Supply together with provider; omit both to "
                                     "use configured child defaults or inherit the parent route.")))
                          "reasoning_effort"
                          (list "type" "string"
                                "description"
                                (if route-defaults
                                    (concatenate
                                     'string
                                     "Adapter-owned reasoning effort for the effective child route. Omit to use a "
                                     "compatible configured effort or the selected model's default.")
                                    (concatenate
                                     'string
                                     "Adapter-owned reasoning effort for the effective child route. Omit to "
                                     "inherit a compatible configured/parent effort or use a newly selected "
                                     "model's default.")))))))
    ;; The model may name one advertised preset; omission applies the deployment
    ;; default or inherits the parent's current preset.  PRESET-SELECTION is the
    ;; delegation preset roster, distinct from this function's MODEL selection.
    (when (and preset-selection
               (subagent-preset-selection-choices preset-selection))
      (setf parameters
            (append parameters
                    (list "agent_preset"
                          (list "type" "string"
                                "enum" (coerce (copy-list
                                                (subagent-preset-selection-choices preset-selection))
                                               'vector)
                                "description"
                                (subagent-preset-selection-description preset-selection))))))
    (when background-enabled
      (setf parameters
            (append parameters
                    (list "run_in_background"
                          (list "type" "boolean"
                                "description"
                                (if continuation-mode
                                    (concatenate
                                     'string
                                     "Whether to run in the background and return a durable subagent id "
                                     "immediately. Defaults to true. Set false to wait for the result when your "
                                     "next action depends on it.")
                                    (concatenate
                                     'string
                                     "Whether to run as a background job and return its id. Defaults to false; "
                                     "collect with job_output or stop with job_kill.")))))))
    parameters))

(defun delegation-request (config arguments requested max-depth &key parent selection)
  "The child request one delegation carries.

ARGUMENTS is the model's input — only `agent_preset' is read here; REQUESTED is the
resolved child route options; MAX-DEPTH is the resolved recursion budget; SELECTION,
when given, validates the model's preset choice against the allowlist and applies
the deployment default to an omission."
  (let ((chosen (when (and selection (subagent-preset-selection-configured-p selection))
                  (subagent-preset-selection-resolve
                   selection
                   (list :agent-preset (json-object-field arguments "agent_preset"))))))
    (append (list :label (json-object-field arguments "description")
                  :prompt (vector (list :type :text
                                        :text (json-object-field arguments "prompt")))
                  :parent parent)
            (when requested (list :agent-options requested))
            ;; Without a selection the deployment's configured default still rides.
            (when (and (null selection) (getf config :agent-preset))
              (list :agent-preset (getf config :agent-preset)))
            (when chosen (list :agent-preset chosen))
            (when max-depth (list :max-depth max-depth)))))

(defun %execute-delegation (runtime-ctx config provider policy route-defaults
                            background-enabled continuation-mode filter subagents
                            jobs llm parent arguments exec)
  "Start, schedule, or collect one delegation of the calling PARENT.

Every refusal this definition can make happens before a child exists: the
provider's capabilities were asserted when it was mounted, the requested route is
resolved through its live adapter, and the Session's policy is enforced here at
the operation that creates the child."
  (let* ((model-request (delegation-model-request arguments))
         (parent-options (parent-agent-options-for-delegation parent))
         (requires-route-preflight (or (has-delegation-model-request model-request)
                                       (has-configured-llm-selection (getf config :agent-options))))
         (configured (if (and requires-route-preflight route-defaults)
                         (%merge-options (list route-defaults (getf config :agent-options)))
                         (getf config :agent-options)))
         (requested (requested-agent-options parent-options configured model-request
                                             (and policy t))))
    (assert-allowed-model-selection policy parent-options requested model-request)
    (when requires-route-preflight
      (unless llm
        (error (concatenate
                'string
                "cannot resolve the selected child LLM route because the `llm` service is unavailable")))
      (preflight-child-llm-route runtime-ctx parent-options requested (execution-signal exec)
                                 (null route-defaults))
      (unless (eq provider (subagent-runtime-get-provider subagents (getf config :provider)))
        (error "subagent provider \"~a\" changed while resolving the child LLM route; retry the delegation"
               (getf config :provider))))
    (%throw-if-aborted (execution-signal exec))
    (let* ((max-depth (subagent-runtime-resolve-max-depth subagents
                                                          (configured-max-depth config)))
           (label (json-object-field arguments "description"))
           (request (delegation-request config arguments requested max-depth
                                        :parent parent))
           (run (resolve-delegation-run arguments background-enabled continuation-mode)))
      (cond
        ((not (getf run :run-in-background))
         (settle-foreground-run
          (subagent-runtime-start subagents (getf config :provider)
                                  (append request (list :signal (execution-signal exec))))))
        (continuation-mode
         ;; Resolves at inbox acceptance: the child owns its own turns from there,
         ;; so this call neither waits for nor collects a result.
         (list "kind" "continuable"
               "subagentId" (getf (subagent-runtime-start-continuable
                                   subagents
                                   (list :provider (getf config :provider)
                                         :label label
                                         :request request
                                         :signal (execution-signal exec)))
                                  :child-id)))
        (t
         (let ((jobs jobs))
           (unless jobs
             (error (concatenate
                     'string
                     "background jobs unavailable: load @deepseek-ai/dsh-jobs and "
                     "@deepseek-ai/dsh-tool-jobs")))
           ;; One-shot background child: job preflight finishes before the starter
           ;; can spawn, and the task-owned signal covers startup.
           (list "kind" "background"
                 "jobId" (job-registry-start
                          jobs
                          (append (list :kind "subagent" :label label)
                                  (list :owner parent)
                                  (list :run (lambda ()
                                               (%background-subagent-run
                                                subagents (getf config :provider)
                                                request))))))))))))

(define-tool subagent-delegation
    (:name "subagent"
     :safety :read
     :slots ((runtime-ctx) (config) (provider) (policy) (route-defaults)
             (background-enabled) (continuation-mode) (filter)
             (subagents) (jobs) (llm)))
  ()
  (let ((parent (execution-agent exec)))
    (unless parent
      ;; Non-agent callers provide no parent for delegation ownership.
      (error (concatenate
              'string
              "subagent tool requires a calling agent "
              "(exec.agent was undefined)")))
    (%execute-delegation
     (subagent-delegation-tool-runtime-ctx tool)
     (subagent-delegation-tool-config tool)
     (subagent-delegation-tool-provider tool)
     (subagent-delegation-tool-policy tool)
     (subagent-delegation-tool-route-defaults tool)
     (subagent-delegation-tool-background-enabled tool)
     (subagent-delegation-tool-continuation-mode tool)
     (subagent-delegation-tool-filter tool)
     (subagent-delegation-tool-subagents tool)
     (subagent-delegation-tool-jobs tool)
     (subagent-delegation-tool-llm tool)
     parent
     (tool-argument-raw args)
     exec)))

(defun subagent-tool-definition (runtime-ctx config provider
                                 &key policy subagents jobs llm)
  "The delegation tool definition for PROVIDER, over RUNTIME-CTX's seams.

POLICY is the exact-route authority captured for the Session this definition
serves, or NIL for the fixed-route definition — which is also what decides whether
the model sees the selection parameters at all.  The deployment's own
`modelSelection' is asserted against the provider when it mounts, because
it requires the provider's `agentOptions' capability even for a Session whose
setting is off.

The wire name and the parameter map are resolved here, at activation time, so the
typed form carries only a default name and an empty static parameter list; both
are constructor overrides, and the body reads the activation-computed arguments
through TOOL-ARGUMENT-RAW."
  (let* ((wording (provider-wording (subagent-provider-inherits-parent-context-p provider)))
         (route-defaults (subagent-provider-agent-route-defaults provider))
         (background-enabled (background-enabled-p config))
         (continuation-mode (continuable-mode-p config))
         (filter (resolve-tool-filter config))
         (preset-selection (make-subagent-preset-selection
                            :agent-preset (getf config :agent-preset)
                            :allowed-agent-presets
                            (let ((presets (getf config :allowed-agent-presets)))
                              (when (vectorp presets) (coerce presets 'list))))))
    (tool-definition-plist
     (make-subagent-delegation-tool
      :runtime-ctx runtime-ctx
      :config config
      :provider provider
      :policy policy
      :route-defaults route-defaults
      :background-enabled background-enabled
      :continuation-mode continuation-mode
      :filter filter
      :subagents subagents
      :jobs jobs
      :llm llm
      :name (tool-name config)
      :description (%tool-description wording config provider route-defaults policy)
      :parameters (%tool-parameters wording config route-defaults policy
                                    :preset-selection preset-selection)
      :output (list :schema (%output-schema)
                    :render #'%output-render)
      ;; Children never mutate the parent session; the one parent-owned write (a
      ;; job registration) is a synchronous commutative insertion.
      :is-concurrency-safe (lambda (arguments)
                             (declare (ignore arguments))
                             t)))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun %assert-provider-configuration (subagents config provider
                                       model-selection-capable continuation-mode)
  "Refuse a provider this configuration cannot be honoured by.

PROVIDER is the registered seam provider the definition delegates to.  Every check
is a capability the deployment's own configuration requires, so an incompatible
provider rejects its registration or this plugin's load rather than failing every
delegation."
  (let ((capabilities (subagent-provider-capabilities provider))
        (name (subagent-provider-name provider)))
    (when (and (subagent-runtime-resolve-max-depth subagents (configured-max-depth config))
               (not (subagent-capabilities-depth-limit-p capabilities)))
      (error (concatenate
              'string
              "tool-subagent: provider \"~a\" cannot enforce maxDepth (no depthLimit "
              "capability) — set maxDepth: 'provider-managed' to leave the recursion "
              "budget to the provider")
             name))
    (when (and (member :agent-options config)
               (not (subagent-capabilities-agent-options-p capabilities)))
      (error "tool-subagent: provider \"~a\" does not support child agentOptions" name))
    (when (and model-selection-capable
               (not (subagent-capabilities-agent-options-p capabilities)))
      (error "tool-subagent: provider \"~a\" does not support child model selection" name))
    (when (and continuation-mode (null (subagent-provider-prepare-continuable provider)))
      (error "tool-subagent: provider \"~a\" does not support `backgroundMode: continuable`" name))))

(defun %install-tool-subagent (ctx config &key policy tools subagents prompts services)
  "Install one delegation definition on CTX, following its provider's lifecycle.

POLICY is the exact-route authority captured for the Session this definition
serves, or NIL for the fixed-route definition.  TOOLS, SUBAGENTS, PROMPTS, and
SERVICES are the composition's instances (SERVICES is the SUBAGENT-SERVICES bundle
the discovery tool reads the LLM registry from).  Answers two values: whether the
definition registered at once, and the list of disposers its registrations own.
The caller owns their lifetime, so a service can withdraw exactly what it added."
  (let ((disposers '()))
    (flet ((keep (dispose)
             (when dispose (push dispose disposers))))
      (when policy
        ;; The discovery tool answers under the same authority as the definition it
        ;; belongs to, so it is installed once here rather than per mount.
        (keep (register-list-subagent-models
               ctx tools (subagent-services-llm services) policy)))
      (let* ((provider-name (getf config :provider))
             (tool-name (tool-name config))
             (background-enabled (background-enabled-p config))
             (continuation-mode (continuable-mode-p config))
             (model-selection-capable (eq t (getf config :model-selection)))
             (mounted nil)
             (installed nil))
        (labels ((mount (provider)
                   (%assert-provider-configuration subagents config provider
                                                   model-selection-capable continuation-mode)
                   (setf mounted
                         (cons provider
                               (tool-runtime-register
                                tools ctx
                                (subagent-tool-definition
                                 ctx config provider
                                 :policy policy
                                 :subagents subagents
                                 :jobs (subagent-services-jobs services)
                                 :llm (subagent-services-llm services)))))
                   (keep (cdr mounted)))
                 (unmount ()
                   (when mounted
                     (funcall (cdr mounted))
                     (setf mounted nil))))
          ;; Register the lifecycle listeners before checking presence, so no
          ;; synchronous change between the two can be missed.
          (keep (host:context-on
                 ctx 'subagent/provider-added
                 (lambda (provider)
                   (when (and (equal (subagent-provider-name provider) provider-name)
                              (null mounted))
                     (mount provider)))))
          (keep (host:context-on
                 ctx 'subagent/provider-removed
                 (lambda (name)
                   (when (and (equal name provider-name) mounted)
                     (unmount)))))
          (let ((present (subagent-runtime-get-provider subagents provider-name)))
            (if present
                (progn (mount present) (setf installed t))
                ;; A backend fiber may activate later; a misspelled provider remains
                ;; visible in this log.
                (host:logger-info
                 (host:context-logger ctx)
                 "subagent provider \"~a\" not registered yet; the \"~a\" tool will register when it appears"
                 provider-name tool-name)))
          (when (and background-enabled continuation-mode)
            ;; The section follows provider availability without its own manual
            ;; lifecycle: empty text is omitted from rendered prompts while the tool
            ;; is absent, and the registration itself stays owned by this service.
            (keep
             (system-prompt-section
              prompts ctx
              (list :name (format nil "tool:~a" tool-name)
                    :order (system-prompt-get-section-order prompts :tool-subagent)
                    :text (lambda (context)
                            (if (or (null mounted)
                                    (null (tool-runtime-get
                                           tools tool-name (getf context :scope))))
                                ""
                                (format nil
                                        (concatenate
                                         'string
                                         "Use ~a in the background by default. Start independent delegations "
                                         "together in one assistant message and continue useful work while they run. "
                                         "Set `run_in_background: false` only when your next action depends on that "
                                         "subagent's result. When a background run settles, the runtime sends you a "
                                         "notice containing its outcome and any final assistant message.")
                                        tool-name)))))))
          (values installed (nreverse disposers)))))))

(defun %fresh-session-p (session)
  "Whether SESSION has no live history yet and is not a resumed seed.

A seeded Session carries its ancestor's prefix, so its first live sequence number
is not zero; a resumed one may start at zero while carrying `session/end-seed'.
That is the original's own test, including the event read it disables a lint for —
which is why this port keeps SESSION-AT."
  (and (zerop (session-first-live-seq session))
       (let ((first (session-at session 0 :decode t)))
         (not (eq :session/end-seed (and first (event-type first)))))))

(defun %selection-policy-for-session (ctx settings projections sessions session)
  "The exact-route authority SESSION's delegation definition must be built under.

A Session that already recorded a policy keeps it.  Otherwise a child Session
inherits its parent's decision — a child cannot widen what its parent was given —
and a fresh top-level Session samples the Host preference.  A captured policy is
written once, before its definition can reach a model request, which is what the
projection's first-write-wins fold enforces.  CTX is only the logger's owner;
PROJECTIONS, SESSIONS, and SETTINGS are the composition's instances."
  (declare (ignore ctx))
  (let ((allowed (subagent-model-selection-policy projections session)))
    (when (null allowed)
      (let ((parent-id (and (eq :subagent (session-header-origin (session-header session)))
                            (session-header-parent-session (session-header session)))))
        (cond
          (parent-id
           (unless sessions
             (error (concatenate
                     'string
                     "tool-subagent: child model-selection inheritance requires the "
                     "Session registry")))
           (let ((parent (session-store-get sessions parent-id)))
             (setf allowed (and parent
                                (subagent-model-selection-policy projections parent)))))
          ((%fresh-session-p session)
           (let ((current (subagent-model-selection-current settings)))
             (setf allowed (and (getf current :enabled)
                                (getf current :allowed-models))))))))
    (when allowed
      (record-subagent-model-selection projections session allowed))
    (when allowed (list :routes allowed))))

(defun %install-tool-subagent-standing
    (ctx config settings tools subagents prompts projections sessions services)
  "Install one definition per Agent this preset composes, in that Agent's scope.

The composition scope decides which Agents belong here: a scoped preset context is
what tells one preset's Agents from another's.  Each Agent's definition is
installed in the Agent's own scope with the policy sampled for its Session, so a
later settings change cannot mutate a live Session — which is why the section's
`onChange' hook does nothing.  Every registration is made from the supplied
instances, so no body resolves a service from the tree.  Answers T."
  (let ((composition-scope (scope-of ctx)))
    (unless composition-scope
      (error (concatenate
              'string
              "tool-subagent: standing `modelSelection` requires a scoped preset "
              "Context")))
    (let ((agents (subagent-services-agents services)))
      (unless agents
        (error (concatenate
                'string
                "tool-subagent: standing `modelSelection` requires the Agent "
                "registry")))
      (let ((installs (make-hash-table :test #'eq))
            (installing (make-hash-table :test #'eq)))
        (labels ((belongs-p (candidate)
                   "Whether CANDIDATE was composed by this preset's scope."
                   (and (member composition-scope
                                 (scope-chain-of (scope-of (agent-ctx candidate)))
                                 :test #'eq)
                        t))
                 (install-scoped (candidate)
                   (or (gethash candidate installs)
                       ;; A non-NIL sentinel: a bare `(when … nil)' answers NIL
                       ;; and OR would fall through into the registration again,
                       ;; recursing through the synchronous `tools/change' emit.
                       (and (gethash candidate installing) :installing)
                       ;; Reserve before the registration runs: tool
                       ;; registration emits `tools/change' synchronously, which
                       ;; re-enters the reconciliation below.
                       (progn
                         (setf (gethash candidate installing) t)
                         (unwind-protect
                              (multiple-value-bind (installed disposers)
                                  (%install-tool-subagent
                                   (agent-ctx candidate) config
                                   :policy (and settings
                                                (%selection-policy-for-session
                                                 ctx settings projections sessions
                                                 (agent-session candidate)))
                                   :tools tools
                                   :subagents subagents
                                   :prompts prompts
                                   :services services)
                                (declare (ignore installed))
                                (setf (gethash candidate installs) disposers)
                                disposers)
                           (remhash candidate installing)))))
                 (remove-scoped (candidate)
                   (let ((disposers (gethash candidate installs)))
                     (when disposers
                       (remhash candidate installs)
                       (handler-case
                           (dolist (dispose disposers)
                             (funcall dispose))
                         (error (condition)
                           (host:logger-warn
                            (host:context-logger ctx) "~a"
                            (format nil
                                    (concatenate
                                     'string
                                     "tool-subagent: failed to remove recomposed Agent "
                                     "\"~a\" definitions: ~a")
                                    (agent-id candidate) condition)))))))
                 (reconcile ()
                   (dolist (candidate (agent-registry-list agents))
                     (if (belongs-p candidate)
                         (install-scoped candidate)
                         (remove-scoped candidate)))))
          ;; The preset-scoped listener admits descendant Agents and installs the
          ;; sampled definition in each Agent's own scope.
          (host:context-on ctx 'agent/created
                             (lambda (payload)
                               (install-scoped (getf payload :agent))))
          (host:context-on ctx 'agent/disposed
                             (lambda (payload)
                               (remove-scoped (getf payload :agent))))
          ;; Reparenting an Agent between standing presets changes its inherited
          ;; tool set and emits `tools/change'; other registry changes are
          ;; idempotent no-ops here.
          (host:context-on ctx 'tools/change
                             (lambda (&rest arguments)
                               (declare (ignore arguments))
                               (reconcile)))
          (reconcile)
          t)))))

(defun apply-tool-subagent (ctx config
                            &key session tools subagents prompts projections
                              settings sessions services)
  "Install one delegation-tool composition on CTX.

CTX owns every registration this makes; CONFIG is the deployment's configuration,
already validated and defaulted by the schema.  TOOLS, SUBAGENTS, PROMPTS,
PROJECTIONS, SETTINGS, SESSIONS, and SERVICES are the composition's instances.
SESSION is the unpublished Session a direct Agent setup supplies, whose captured
route policy this definition serves; omitted, a `modelSelection' composition
installs one definition per Agent its preset scope composes.

Answers T when the definition registered at once and NIL while it waits for its
configured provider to appear, so a caller can observe which happened."
  ;; Direct apply() bypasses the schema library's numeric constraints.  A direct-apply
  ;; omission stays capless (the schema default only runs through the loader).
  (unless (eq :provider-managed (configured-max-depth config))
    (assert-subagent-max-depth (getf config :max-depth)))
  ;; Reject an empty explicit filter at load instead of failing every delegation.
  (resolve-tool-filter config)
  (let* ((projections (or projections (subagent-services-projections services)))
         (selection-disposer
           (when projections
             ;; The durable policy unit belongs to the composition, not to one
             ;; per-Session definition: register it before the Session's
             ;; authority is sampled, so that first read sees its own state.
             (let ((handle (session-projection-registry-register
                            projections ctx
                            subagent-model-selection-projection-definition)))
               (setf *model-selection-handle* (cons projections handle))
               (lambda ()
                 (projection-handle-dispose handle)
                 (when (and *model-selection-handle*
                            (eq (car *model-selection-handle*) projections))
                   (setf *model-selection-handle* nil)))))))
    (multiple-value-bind (installed disposers)
        (if (not (eq t (getf config :model-selection)))
            (%install-tool-subagent
             ctx config
             :tools tools :subagents subagents :prompts prompts :services services)
            (progn
              (unless settings
                (error (concatenate
                        'string
                        "tool-subagent: `modelSelection` requires the Host "
                        "`subagent-model-selection` service (the `subagent-model-selection-config` "
                        "plugin of this system); mount it in the Host scope")))
              (if session
                  (%install-tool-subagent
                   ctx config
                   :policy (%selection-policy-for-session
                            ctx settings projections sessions session)
                   :tools tools :subagents subagents :prompts prompts :services services)
                  (%install-tool-subagent-standing
                   ctx config settings tools subagents prompts projections sessions
                   services))))
      (values installed
              (if selection-disposer
                  (cons selection-disposer disposers)
                  disposers)))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service tool-subagent-service
    (:mixins disposable-service-mixin
     :documentation
     "One model-facing delegation tool per configured subagent provider.

CONTEXT owns the tool and prompt registrations, SUBAGENTS is the subagent runtime,
TOOLS and PROMPTS are the two registries, SERVICES is the SUBAGENT-SERVICES bundle
(the discovery half reads its LLM and job registries from it), SETTINGS is the
optional `subagent-model-selection' Host preference, and CONFIGURATION is the row's
settings.  ACTIVATE installs the definition and keeps its disposers; DEACTIVATE
runs them in reverse.")
  ((context :initarg :context :reader tool-subagent-service-context)
   (subagents :initarg :subagents :reader tool-subagent-service-subagents)
   (tools :initarg :tools :reader tool-subagent-service-tools)
   (prompts :initarg :prompts :reader tool-subagent-service-prompts)
   (services :initarg :services :initform nil :reader tool-subagent-service-services)
   (settings :initarg :settings :initform nil :reader tool-subagent-service-settings)
   (configuration :initarg :configuration :initarg :config :initform nil
                  :reader tool-subagent-service-configuration)))

(defmethod activate ((service tool-subagent-service))
  (unless (and (tool-subagent-service-context service)
               (tool-subagent-service-subagents service)
               (tool-subagent-service-tools service)
               (tool-subagent-service-prompts service))
    (error "native tool-subagent requires :CONTEXT, :SUBAGENTS, :TOOLS, and :PROMPTS"))
  (multiple-value-bind (installed disposers)
      (apply-tool-subagent
       (tool-subagent-service-context service)
       (resolve-tool-subagent-config
        (or (tool-subagent-service-configuration service)
            (make-tool-subagent-config '())))
       :tools (tool-subagent-service-tools service)
       :subagents (tool-subagent-service-subagents service)
       :prompts (tool-subagent-service-prompts service)
       :projections (subagent-services-projections
                     (tool-subagent-service-services service))
       :sessions (subagent-services-sessions
                  (tool-subagent-service-services service))
       :settings (tool-subagent-service-settings service)
       :services (tool-subagent-service-services service))
    (declare (ignore installed))
    (service-add-disposers service (reverse disposers)))
  service)
