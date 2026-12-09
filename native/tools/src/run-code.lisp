;;;; run-code.lisp --- the reserved run_code transport
;;;;
;;;; Port of @deepseek-ai/dsh-tools (src/ptc.ts).  INDEX.LISP keeps the registry
;;;; and the execution pipeline; this file keeps the one tool that presents a
;;;; whole deployment as a program-running surface, with the nested sub-dispatch
;;;; it schedules.
;;;;
;;;; Upstream has PTC and the registry in two modules that import each other; ES
;;;; module hoisting resolves the cycle.  Here INDEX's view constructor calls
;;;; CREATE-RUN-CODE-TOOL and this file calls the scheduler, so the cycle is the
;;;; same.  The caller in INDEX is compiled against a DECLAIM FTYPE and this file
;;;; loads after it: one forward declaration instead of one monolithic file.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; The run_code bridge
;;; ---------------------------------------------------------------------------
;;; The reserved transport presents a whole deployment as ONE program-running
;;; tool.  Programs call the registry's agent-visible tools through nested
;;; executions scheduled under the native contract; each sub-dispatch is logged
;;; for reconstruction, while only the outer curated result enters model history.
;;;
;;; The bridge receives the registry-private capabilities it needs as closures —
;;; the `requireRuntime' idiom: an operation only the owning registry can mint
;;; stays off its public service API and flows here as a parameter instead.

(defparameter +run-code-description-param-description+
  (concatenate 'string
               "Clear, concise description of what this program does in active"
               " voice, 5-10 words (shown in the UI). Examples: \"Count TODO"
               " markers across packages\"; \"Read failing test and its"
               " fixture\"; \"Rename config key in every cordis.yml\".")
  "The `description' parameter's model-facing text.

Language-independent — the UI label contract is the same for every runtime — and
shared between the static spec and the language-aware parameter getter, so the
two emissions can never drift.")

(defparameter +run-code-controls+
  (list "timeoutMs"
        (list "type" "number"
              "description" "Positive elapsed-time budget in milliseconds, capped by the deployment maximum.")
        "sandbox_permissions"
        (list "type" "string"
              "enum" (map 'vector #'%mode-name +escalation-targets+)
              "description" "Wider sandbox mode for this complete program execution; requires justification and approval.")
        "justification"
        (list "type" "string"
              "description" "Reason this complete program needs wider access, shown to the user for approval."))
  "The three optional `run_code' controls, as a parameter-schema fragment.

The escalation targets are advertised as the wire strings the model writes, which
is this port's one crossing between the keyword mode vocabulary and the schema's
string enum.")

(defun control-parameters (runtime)
  "The controls RUNTIME can actually honour.

A deployment with no mounted runtime — the doc-catalog harvest, which never feeds
a model — advertises all three; otherwise a control the runtime cannot support is
omitted rather than advertised and then refused, which is what tells the model the
lever does not exist instead of teaching it to try."
  (if (null runtime)
      +run-code-controls+
      (let ((timeout (ptc-runtime-timeout runtime)))
        (append
         (when timeout
           (list "timeoutMs"
                 (list "type" "number"
                       "description"
                       (format nil (concatenate 'string
                                                "Positive elapsed-time budget in milliseconds, including"
                                                " nested tool and approval waits. Default ~a; capped at ~a."
                                                " Zero does not disable the deadline.")
                               (getf timeout :default-ms) (getf timeout :max-ms)))))
         (when (ptc-runtime-sandbox-mode runtime)
           (list "sandbox_permissions" (%field +run-code-controls+ "sandbox_permissions")
                 "justification" (%field +run-code-controls+ "justification")))))))

(defun escalation-guidance (runtime)
  "The escalation sentence RUNTIME's programs earn, or the empty string.

Every clause answers a question the model would otherwise ask only after being
denied: what the grant covers, why nested tools still ask, when to request one,
and whether retrying repeats side effects."
  (if (or (null runtime) (null (ptc-runtime-sandbox-mode runtime)))
      ""
      (concatenate 'string
                   " A sandbox escalation approves this complete program for one execution only."
                   " Nested tools retain their own policies and approvals. Request wider access"
                   " only after evidence of a denial. Earlier effects may already have completed:"
                   " inspect them before explicitly retrying. Programs are never replayed automatically.")))

(alexandria:define-constant +typescript-flavor+ (list :description
        (concatenate 'string
                     "Execute a TypeScript program against the available tools. Takes two required "
                     "arguments: `code`, the BODY of an async function (erasable syntax only; top-level "
                     "`await` and `return` work), and `description`, a short summary of what the program "
                     "does. Call tools as `await tools.name(args)` per the declarations in the system "
                     "prompt. Only what you print or return is program output — curate it. Image-bearing "
                     "subtool results are attached after the run.")
        :code-description "The program: the body of an async TypeScript function.")
  :test #'equalp
  :documentation "The TypeScript `run_code' flavor, and the fallback for a schema read with no
runtime mounted.

A real assembly always resolves a runtime first, so the model never sees this
fallback outside its own language.")

(alexandria:define-constant +python-flavor+ (list :description
        (concatenate 'string
                     "Execute a Python program against the available tools. Takes two required "
                     "arguments: `code`, the BODY of an async function (top-level `await` and `return` "
                     "work), and `description`, a short summary of what the program does. Call tools as "
                     "`await tools.name(args)` per the declarations in the system prompt. Use "
                     "`print(...)` and/or `return <value>` for program output — curate it. Image-bearing "
                     "subtool results are attached after the run.")
        :code-description "The program: the body of an async Python function.")
  :test #'equalp
  :documentation "The Python flavor, matching the Python SDK projection's own usage instructions.")

(alexandria:define-constant +typescript-repl-flavor+ (list :description
        (concatenate 'string
                     "Execute a TypeScript program against the available tools. Takes two required "
                     "arguments: `code`, the program to execute, and `description`, a short summary of "
                     "what the program does. Call tools as `await tools.name(args)` per the declarations "
                     "in the system prompt. Curate the program output. Image-bearing subtool results are "
                     "attached after the run.")
        :code-description "The TypeScript program to execute, following this tool's execution instructions.")
  :test #'equalp
  :documentation "The TypeScript flavor of a REPL runtime, whose programs print their output.

A REPL keeps state between evaluations, so its `code` is the program itself rather
than the body of a function: there is no `return` position to describe.")

(defparameter +run-code-flavors+
  (list (cons "typescript" +typescript-flavor+)
        (cons "typescript-repl" +typescript-repl-flavor+)
        (cons "python" +python-flavor+))
  "Language → `run_code' schema flavor, mirroring +SDK-RENDERERS+.

The emitted flavor MUST match the semantics the same language's SDK instructions
promise, so the model never receives a TypeScript schema beside a Python SDK.  The
two tables share +PTC-SDK-LANGUAGES+, so a language added to one and not the other
is caught by a test instead of by a mounted runtime that reports it.")

(defun resolve-flavor (peek-runtime)
  "The flavor for the loaded runtime's language, read at schema-emission time.

PEEK-RUNTIME answers the mounted runtime without demanding one.  No runtime
degrades to TypeScript, which the readers and the catalog harvest rely on and
which never feeds a model, because WIRE-SCHEMAS validates the runtime before
projecting.  A mounted runtime whose language has no entry fails loud, exactly as
the registry's assembly-time check rejects it."
  (let ((runtime (funcall peek-runtime)))
    (if (null runtime)
        +typescript-flavor+
        (let ((language (ptc-runtime-language runtime))
              (format (ptc-runtime-program-format runtime)))
          ;; A TypeScript runtime presents the function-body flavor only when it
          ;; says so; `repl' and `script' both have no `return' position, so they
          ;; share the program-execution flavor the way the original's
          ;; non-function-body branch does.
          (or (cdr (assoc (if (and (equal language "typescript") (eq format :function-body))
                              "typescript"
                              (if (equal language "typescript")
                                  "typescript-repl"
                                  language))
                          +run-code-flavors+ :test #'equal))
            (error 'unsupported-runtime-language-error
                   :table "run_code schema flavor"
                   :language (ptc-runtime-language runtime)
                   :known (format nil "~{~s~^, ~}" (mapcar #'car +run-code-flavors+))))))))

(alexandria:define-constant +run-code-output-spec+ (list "type" "object" "additionalProperties" nil
        "properties"
        (list "logs" (list "type" "array" "required" t "items" (list "type" "string"))
              "result" (list "type" "json")
              "sandbox" (list "type" "object" "additionalProperties" nil
                              "properties"
                              (list "mode" (list "type" "string" "required" t
                                                 "enum" (vector "read-only" "workspace-write" "danger-full-access"))
                                    "denied" (list "type" "boolean" "required" t)
                                    "enforcement" (list "type" "string"
                                                        "enum" (vector "full" "partial"))))))
  :test #'equalp
  :documentation "The transport's canonical output contract, verbatim from the original.

The sandbox mode is a string enum, so the runtime seam's keyword mode is converted
to its wire spelling at the one place the two vocabularies meet (see
%SANDBOX-OUTPUT).")

(defun %sandbox-output (outcome)
  "One run's file-policy outcome, in the declared output's wire spelling."
  (let ((outcome (sandbox-outcome-from-plist outcome)))
    (list* "mode" (%mode-name (sandbox-outcome-mode outcome))
           "denied" (sandbox-outcome-denied outcome)
           (when (sandbox-outcome-enforcement outcome)
             (list "enforcement" (%mode-name (sandbox-outcome-enforcement outcome)))))))

(defun %run-code-output (runtime result)
  "One run's canonical output, or the canonical code-run failure.

A program failure is a field on the run result rather than a signal out of the
runtime, so the conversion to a model-facing failure happens here: the text
carries the failure kind, the program's own message, and whatever the substrate
captured, which is what lets the model self-correct on the next attempt."
  (let ((failure (getf result :error)))
    (if failure
        (let* ((logs (getf result :logs))
               (sandbox (let ((raw (getf result :sandbox)))
                          (and raw (sandbox-outcome-from-plist raw))))
               (logs-text (if (plusp (length logs))
                              (format nil "~%Captured output:~%~{~a~^~%~}" (coerce logs 'list))
                              ""))
               (sandbox-text (if (null sandbox)
                                 ""
                                 (format nil "~%File sandbox: ~a~a~a."
                                         (%mode-name (sandbox-outcome-mode sandbox))
                                         (if (sandbox-outcome-enforcement sandbox)
                                             (format nil "; enforcement: ~a"
                                                     (%mode-name (sandbox-outcome-enforcement sandbox)))
                                             "")
                                         (if (sandbox-outcome-denied sandbox) "; operation denied" "")))))
          (error (make-code-run-failed-error
                  (format nil "code run failed (~(~a~)): ~a~a~a~a"
                          ;; The kind is the original's lowercase closed vocabulary
                          ;; (`exception', `timeout', `abort', `worker-exit') and the
                          ;; model-visible sentence spells it as it stands.
                          (getf failure :kind)
                          (getf failure :message)
                          logs-text
                          sandbox-text
                          (if (and sandbox (sandbox-outcome-denied sandbox))
                              (escalation-guidance runtime)
                              "")))))
        (append (list "logs" (getf result :logs))
                (when (getf result :sandbox)
                  (list "sandbox" (%sandbox-output (getf result :sandbox))))
                (when (%stated-p result :value)
                  (list "result" (getf result :value)))))))

(defun %forward-ptc-result (exec result)
  "Forward one settled sub-dispatch's context and turn conclusion to EXEC.

EXEC is the OUTER `run_code' execution, which is what the composite ferries the
nested result's context and terminal marker back to; a sub-dispatch's own
execution is read by nobody once it has settled.  Only an authoritative nested
success can conclude the enclosing run.  A successful image-bearing result is
carried as a fresh plugin-sourced message, because an image cannot ride a
text-only tool result."
  (let ((result (tool-result-from-plist result)))
    (when (and (not (tool-result-is-error-p result))
               (some (lambda (block) (eq :image (content-block-type block)))
                     (tool-result-content result)))
      (funcall (execution-defer-context exec)
               (encode-message (create-user-message (tool-result-content result)
                                                    (list :kind :ptc-mode)))))
    (dolist (context (coerce (%contexts (tool-result-additional-contexts result)) 'list))
      (funcall (execution-defer-context exec) context))
    (when (tool-result-concludes-turn-p result)
      (funcall (execution-conclude-turn exec)))))

(defun %append-ptc-settle (parent agent name sub-call-id normalized result shape-dispatch-log)
  "Append the sub-dispatch's settle event, whose content the log waterfall may reshape.

Only the DURABLE copy is affected: the program already received the structured
value, and the model sees neither.  The logged arguments are the sibling parse of
the dispatched value — byte-identical JSON, a separate cons — so a tool that
mutates its own arguments cannot desync the record from what it actually
received."
  (let* ((result (tool-result-from-plist result))
         (logged (funcall shape-dispatch-log
                          (list :exec parent
                                :agent agent
                                :sub-call-id sub-call-id
                                :name name
                                :is-error (tool-result-is-error-p result)
                                :content (tool-result-content result)))))
    (session-append
     (agent-session agent) :tool/ptc-dispatch
     (append (list :root-call-id (execution-root-call-id parent)
                   :parent-call-id (execution-call-id parent)
                   :sub-call-id sub-call-id
                   :name name
                   :arguments (getf normalized :logged)
                   :is-error (tool-result-is-error-p result))
             (let ((info (tool-result-error-info result)))
               (when info (list :error info)))
             (list :content logged)))))

(defun %dispatch-ptc-sub-call (scheduler input parent name sub-call-id normalized shape-dispatch-log)
  "Run one `run_code' sub-dispatch through the staged scheduler and log both halves.

The ORDER is the native loop's: a start append, then prepare (pre-execute and the
guards), then the body, then finalize or finish (post-execute and the content
transform), then the settle append — in submission order.  What the original's
driver lane additionally bought is overlap between the body stages, which a
sequential host cannot have (see the file header)."
  (let ((agent (execution-agent parent)))
    (when agent
      (session-append (agent-session agent) :tool/ptc-dispatch-start
                      (list :root-call-id (execution-root-call-id parent)
                            :parent-call-id (execution-call-id parent)
                            :sub-call-id sub-call-id
                            :name name
                            :arguments (getf normalized :logged))))
    (let ((prepared (funcall (tool-scheduler-prepare scheduler) input)))
      (multiple-value-bind (kind result exec)
          (if (eq (tool-stage-kind prepared) :dispatch)
              (let ((dispatched (funcall (tool-scheduler-dispatch scheduler)
                                         (tool-stage-exec prepared))))
                (values (tool-stage-kind dispatched)
                        (tool-stage-result dispatched)
                        (tool-stage-exec prepared)))
              (values (tool-stage-kind prepared)
                      (tool-stage-result prepared)
                      (tool-stage-exec prepared)))
        (let ((final (tool-result-from-plist
                      (if (eq kind :post-result)
                          (funcall (tool-scheduler-finalize scheduler) exec result)
                          (funcall (tool-scheduler-finish scheduler) exec result)))))
          (%forward-ptc-result parent final)
          (when agent
            (%append-ptc-settle parent agent name sub-call-id normalized final shape-dispatch-log))
          final)))))

(defun %ptc-binding (scheduler parent schema name shape-dispatch-log run-signal counter)
  "One program-visible binding for SCHEMA, as a function of the raw arguments.

The binding is where the program's world meets the registry's: it validates and
detaches the arguments before anything durable sees them, refuses to start work
for a run that is already over, and discards a result that arrived after the run
ended rather than handing the program a value from a run that no longer exists."
  (lambda (raw-args)
    (when (abort-signal-aborted-p run-signal)
      (error 'run-over-not-dispatched-error
             :reason (abort-signal-reason run-signal) :name name))
    (let ((normalized (%json-normalize-args raw-args)))
      (incf (car counter))
      (let* ((sub-call-id (format nil "~a:ptc:~d" (execution-call-id parent) (car counter)))
             (input (append (list :call-id sub-call-id
                                  :root-call-id (execution-root-call-id parent)
                                  :name name
                                  :schema schema
                                  :arguments (getf normalized :dispatched))
                            (when (execution-agent parent) (list :agent (execution-agent parent)))
                            ;; The program runs under the step's admission, so a
                            ;; sub-dispatch is admitted by the same set.  Without
                            ;; it a conditional tool's binding would be denied as
                            ;; unknown at dispatch after being offered in the SDK.
                            (when (execution-tool-set parent)
                              (list :tool-set (execution-tool-set parent)))
                            (list :parent (execution-token parent)
                                  :signal run-signal)))
             (result (%dispatch-ptc-sub-call scheduler input parent name
                                             sub-call-id normalized shape-dispatch-log)))
        (when (abort-signal-aborted-p run-signal)
          (error 'run-over-result-discarded-error
                 :reason (abort-signal-reason run-signal) :name name))
        (if (tool-result-is-error-p result)
            ;; The program sees the message and the binding name only: native
            ;; content and internal error metadata stay outside its contract.
            (error "~a" (getf (tool-result-error result) :message))
            (tool-result-value result))))))

(defun %run-code-cwd (registry agent signal)
  "The Session's current working directory for a run_code program, or NIL.

The original resolves this through `workingDirectory.ensure' and refuses an
Agent-owned program when the service is absent.  This port uses the committed
directory when the composition injects the service and otherwise falls back to the
Session header's original directory, so a deployment that mounts none keeps the
pre-0.2.1 behavior; the fallback is stated in the file header and disappears when
every composition mounts the service.  The value is captured when the program
starts, so a nested directory change affects later calls, not the running program.

The service is the registry's constructor argument, never a lookup through the
Agent's context: a preset row's scope cannot see the hosting tree's services."
  (when agent
    (let ((service (tool-runtime-service-working-directory registry)))
      (if service
          (working-directory-service-ensure service agent :signal signal)
          (session-header-cwd (session-header (agent-session agent)))))))

(defun %run-code-program (registry options args exec run-signal)
  "Run one `run_code' program under RUN-SIGNAL and answer its canonical output.

Everything that can refuse the call before a program exists happens here: the
description must be a sentence, the escalation pairing must be well formed, and
the budget must be one the runtime supports."
  (let ((description (%field args "description")))
    (when (or (not (stringp description))
              (zerop (length (string-trim +whitespace+ description))))
      (error 'description-invalid-error)))
  (let* ((runtime (funcall (getf options :require-runtime)))
         (timeout (%field args "timeoutMs")))
    (validate-escalation-args (%field args "sandbox_permissions") (%field args "justification"))
    (when (%stated-p args "timeoutMs")
      (when (null (ptc-runtime-timeout runtime))
        (error 'timeout-unsupported-error))
      (unless (and (%json-number-p timeout) (plusp timeout))
        (error 'timeout-invalid-error)))
    (let* ((standing (when (ptc-runtime-sandbox-mode runtime)
                       (funcall (getf options :resolve-sandbox-policy) exec)))
           (policy standing))
      (when (and (%stated-p args "sandbox_permissions") (%stated-p args "justification"))
        (unless standing
          (error 'sandbox-permissions-unsupported-error))
        (setf policy
              (%with-field standing :mode
                          (approve-escalation
                           (list :requested-mode (%mode-keyword (%field args "sandbox_permissions"))
                                 :justification (%field args "justification")
                                 :effective-mode (getf standing :mode)
                                 :subject "program")
                           (list :approver (funcall (getf options :peek-approver))
                                 :agent (execution-agent exec)
                                 :call-id (execution-call-id exec)
                                 :tool-name +run-code-name+
                                 :signal (execution-signal exec))))))
      (%throw-if-aborted (execution-signal exec))
      (let* ((agent (execution-agent exec))
             (scheduler (tool-runtime-scheduler registry))
             (shape-dispatch-log (getf options :shape-dispatch-log))
             (functions (make-hash-table :test #'equal))
             (counter (cons 0 nil)))
        ;; The program can bind exactly what its prompt promised: the calling
        ;; agent's visible set, minus the transport itself.  A hash table has no
        ;; prototype chain, so a tool named `__proto__' is an ordinary key here,
        ;; which is what the original's null-prototype table buys.
        (dolist (schema (coerce (tool-runtime-schemas registry agent (execution-tool-set exec))
                                'list))
          (let ((name (getf schema :name)))
            (unless (equal name +run-code-name+)
              (setf (gethash name functions)
                    (%ptc-binding scheduler exec schema name
                                  shape-dispatch-log run-signal counter)))))
        (let* ((spec (append (list :program (%field args "code")
                                   :bindings (vector (list :global "tools"
                                                           :functions functions
                                                           :error-class (list :name "ToolCallError"
                                                                              :member-name-property "toolName")))
                                   :signal run-signal)
                             (let ((cwd (%run-code-cwd registry agent run-signal)))
                               (when cwd (list :cwd cwd)))
                             (when policy (list :sandbox-policy policy))
                             (when (%stated-p args "timeoutMs")
                               (list :timeout-ms (getf args "timeoutMs")))))
               (result (ptc-runtime-run runtime (ptc-runtime-resolve runtime spec))))
          ;; A caller's cancellation supersedes the runtime's own abort report: the
          ;; program did not fail, the caller stopped it.  The original throws an
          ;; AbortError carrying TOOL_ABORTED and drops the captured output and
          ;; sandbox summary.  Here the body cannot answer with a result the
          ;; dispatcher would classify as cancellation — it only does that for a
          ;; well-formed success value that settles under an aborted signal — so
          ;; answer the empty successful run and let the dispatcher supersede it.
          (if (and (eq (getf (getf result :error) :kind) :abort)
                   (let ((signal (execution-signal exec)))
                     (and signal (abort-signal-aborted-p signal))))
              (list "logs" (vector))
              (%run-code-output runtime result)))))))

(defun run-code-execute (registry options args exec)
  "The `run_code' body: a run-scoped abort around one program, with the outer
signal's cancellation relayed in and the run's own settlement firing on exit.

The run-scoped signal follows the OUTER signal in and fires when the run settles
for ANY reason, so an in-flight sub-dispatch is aborted rather than orphaned.  A
sequential host has nothing left to drain at that point — every sub-dispatch
settled inside its own binding call — which is the one clause of the original's
teardown this port cannot and need not reproduce."
  (let ((run-signal (make-abort-signal)))
    (let ((unlisten (abort-signal-listen
                     (execution-signal exec)
                     (lambda (reason) (abort-signal-abort run-signal reason)))))
      (unwind-protect
           (%run-code-program registry options args exec run-signal)
        (abort-signal-abort run-signal "run_code settled")
        (funcall unlisten)))))

(defun create-run-code-tool (registry options)
  "Build the `run_code' tool definition.

The registry reserves it as presentation infrastructure under non-native modes,
outside the filterable global and scoped capability layers.

The static description and `code' parameter description below are placeholders:
the language-aware sources installed at the end replace both at schema-emission
time, so the schema the MODEL sees matches the SDK section's language.  Argument
VALIDATION still keys off the static spec, which is language-independent — one
required string `code'."
  (let* ((peek-runtime (getf options :peek-runtime))
         (definition
           (define-tool
             (list
              :name +run-code-name+
              :safety :execute
              :description (getf +typescript-flavor+ :description)
              :parameters (list* "code" (list "type" "string" "required" t
                                              "description" (getf +typescript-flavor+ :code-description))
                                "description" (list "type" "string" "required" t
                                                    "description" +run-code-description-param-description+)
                                 +run-code-controls+)
              :output (list :schema +run-code-output-spec+
                            :render
                            (lambda (args value)
                              (declare (ignore args))
                              (let ((sandbox (%field value "sandbox"))
                                    (parts '()))
                                (dolist (part (list (format nil "~{~a~^~%~}"
                                                            (coerce (%field value "logs") 'list))
                                                    (if (%stated-p value "result")
                                                        (render-value (%field value "result"))
                                                        "")))
                                  (unless (zerop (length part)) (push part parts)))
                                (when (equal "partial" (and sandbox (%field sandbox "enforcement")))
                                  (push "File sandbox enforcement is partial on this host." parts))
                                (when (and sandbox (eq t (%field sandbox "denied")))
                                  (push (concatenate 'string
                                                     "The " (%field sandbox "mode")
                                                     " file sandbox denied an operation."
                                                     (escalation-guidance (funcall peek-runtime)))
                                        parts))
                                (vector (list :type :text
                                              :text (if parts
                                                        (format nil "~{~a~^~%~}" (nreverse parts))
                                                        "(run_code completed with no output)"))))))
              :execute (lambda (args exec) (run-code-execute registry options args exec))
              ;; The model-authored description is the call's always-visible UI
              ;; label; the program itself rides the raw input.
              :present-call (lambda (args)
                              (list :card :generic
                                    :title (%field args "description")
                                    :kind :execute
                                    :raw-input (%field args "code")))))))
    ;; Resolve the language flavor lazily, at the moment the registry projects the
    ;; schema.  The definition is minted once at registration, before a runtime is
    ;; known; deferring here is the least invasive point that still emits the
    ;; loaded runtime's language.
    (setf (getf definition "description-source")
          (lambda ()
            (let* ((runtime (funcall peek-runtime))
                   (instructions (and runtime (ptc-runtime-execution-instructions runtime))))
              (concatenate 'string
                           (getf (resolve-flavor peek-runtime) :description)
                           (if instructions (format nil " ~a" instructions) "")
                           (if runtime " The working directory is the Session's current directory." "")
                           (escalation-guidance runtime)))))
    ;; Recompile through the same spec→schema projection DEFINE-TOOL used, so the
    ;; emitted schema always matches the validated specification.
    (setf (getf definition "parameters-source")
          (lambda ()
            (parameter-schema-spec-to-json-schema
             (list* "code" (list "type" "string" "required" t
                                 "description" (getf (resolve-flavor peek-runtime) :code-description))
                    "description" (list "type" "string" "required" t
                                        "description" +run-code-description-param-description+)
                    (control-parameters (funcall peek-runtime))))))
    definition))
