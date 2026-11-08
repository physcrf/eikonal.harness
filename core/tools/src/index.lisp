;;;; index.lisp --- the tool registry, its execution pipeline, and the PTC bridge
;;;;
;;;; Port of @deepseek-ai/dsh-tools (src/index.ts and src/ptc.ts).  The registry
;;;; is a Cordis service: it owns the tool registrations, resolves one visibility
;;;; view per scope, executes calls through a six-listener waterfall pipeline,
;;;; and builds the reserved `run_code` transport that presents a whole
;;;; deployment as one program-running tool.
;;;;
;;;; index.ts and ptc.ts are two files here, as upstream.  They import each other
;;;; — ptc.ts reads the registry's staged scheduler and its `executionMode' and
;;;; `schemas', while index.ts builds its reserved transport through ptc.ts's
;;;; `createRunCodeTool' factory.  ES modules resolve that cycle by hoisting; this
;;;; port compiles serially, so the view constructor below is compiled against a
;;;; DECLAIM FTYPE and RUN-CODE.LISP loads after this file.  The factory takes
;;;; the registry as a parameter, so no global state carries the dependency.
;;;;
;;;; Differences from the original, in addition to the standing ones every batch
;;;; records (plists for objects, general vectors for arrays, NIL for false, the
;;;; symbol `NULL' for null, keywords for closed vocabularies, no event loop):
;;;;
;;;;   `run_code''s directory falls back to the Session header
;;;;     The original resolves every Agent-owned program's directory through
;;;;     `ctx.get('workingDirectory')' and refuses the call when the service is
;;;;     absent.  This port asks the calling Agent's own context for the service and
;;;;     uses its committed directory when the composition mounts it, otherwise the
;;;;     Session header's original directory — the pre-0.2.1 behavior, kept so a
;;;;     deployment that has not mounted the service keeps working.  The fallback
;;;;     disappears when every composition mounts it.
;;;;
;;;;   A tool definition is a plist keyed by the wire field names
;;;;     `ToolDefinition extends ToolSchema' and the SDK projections read the same
;;;;     object, so the definition keeps `"name"'/`"description"'/`"parameters"'
;;;;     and its `"output"' sub-plist in that spelling and the runtime-only
;;;;     members ride as further string keys.  A definition therefore passes
;;;;     straight to RENDER-TOOLS-SDK, which is the property the original gets
;;;;     from the shared interface.
;;;;
;;;;   `Error.name' is the condition class
;;;;     The original reports `{ name, code }' for a structured failure, where
;;;;     `name' is the Error subclass constructor name — a string.  LLM's error
;;;;     unit already records the port's answer for that spelling: the class name
;;;;     `(class-name (class-of c))' rendered lowercase, so a `ToolNotFoundError'
;;;;     reports "tool-not-found-error".  It has to be a string and not the
;;;;     symbol, because the info rides the durable result and a symbol has no
;;;;     JSON spelling.  The two canonical cancellation results are the
;;;;     exception: their name is the literal string "AbortError", because
;;;;     upstream writes that literal by hand rather than deriving it, and
;;;;     deriving it here would invent a condition class the original has not.
;;;;
;;;;   A tool definition's lazy members are thunks
;;;;     `createRunCodeTool' installs getters for `description' and `parameters'
;;;;     so the model-facing schema matches the loaded runtime's language, which
;;;;     is not known when the definition is minted.  A plist has no getter, so a
;;;;     definition may carry a function under DESCRIPTION-SOURCE or
;;;;     PARAMETERS-SOURCE instead of the literal, and the registry reads through
;;;;     it; the two projections the definition feeds are recomputed per call,
;;;;     which is the same laziness the original's `defineProperty' pair buys.
;;;;
;;;;   The PTC dispatch lane is serialized
;;;;     The original's per-run scheduler overlaps parallel-classified sub-calls
;;;;     and orders their commits through a head-of-line cursor.  There is no
;;;;     event loop here, so a program's binding calls run one at a time inside
;;;;     the host's own execution: every sub-dispatch starts and settles inside
;;;;     its binding call, in submission order, and the pool, the barrier idle
;;;;     flag, and the wakeup protocol have nothing left to coordinate.  What
;;;;     survives is the ORDER the lane bought — the dispatch-start append, then
;;;;     prepare, then the body, then finalize/finish, then the settle append,
;;;;     all in submission order — and the abort of a queued call, which in a
;;;;     sequential run can only mean a call the program had not reached yet.
;;;;
;;;;   `TOOL_RUNTIME_SCHEDULER' is a function
;;;;     The original keys the staged scheduler interface with a private unique
;;;;     symbol so it stays off the generated service API while the agent loop
;;;;     can still reach it.  A Common Lisp caller reaches a staged interface
;;;;     through an exported function, so TOOL-RUNTIME-SCHEDULER answers the
;;;;     plist of four stages.
;;;;
;;;;   The escalation approver is an adapter class
;;;;     `approveEscalation' takes an approval object, and upstream's
;;;;     `escalationApprover' is a structural interface, so the approval service
;;;;     satisfies it with no import in either direction.  Common Lisp has no
;;;;     structural typing, and EIKONAL.HARNESS.SANDBOX's abstract ESCALATION-APPROVER is
;;;;     the seam it left for this ("a tool layer's approval object satisfies it
;;;;     by subclassing"), so this file defines that subclass and forwards each
;;;;     request to APPROVAL-SERVICE-REQUEST.  The cost is a runtime dependency
;;;;     on `eikonal.harness.interaction.user-approval' where upstream needed a type import.
;;;;
;;;;   Cancellation is observed, not raced
;;;;     The original's pipeline awaits listeners and races them against the
;;;;     caller signal, so an abort landing while a listener is pending wins and
;;;;     the late answer is discarded.  There is no event loop here: every
;;;;     listener and every tool body runs to completion inside the call, so the
;;;;     caller signal can only be observed BEFORE a stage begins or while its
;;;;     own synchronous work runs.  The pipeline keeps the original's checks and
;;;;     its canonical outcomes — a body that was not invoked reports
;;;;     ABORTED_BEFORE_DISPATCH and an invoked one reports ABORTED — and it
;;;;     keeps `fuseToolSignals' as a real fuse, because an around-dispatch
;;;;     wrapper may hand the body a signal that aborts mid-call.
;;;;
;;;;   The observer notification contains failures instead of ignoring them
;;;;     `tools/result' is dispatched by `context-parallel' rather than
;;;;     `context-emit': the port's emit does not contain a throwing listener,
;;;;     and an observer failure must never fail the call.  The cost is that an
;;;;     `internal/dispatch' diagnostic reports mode :PARALLEL for this event
;;;;     where the original reports `emit'.

(in-package #:eikonal.harness.core.tools)

;;; RUN-CODE.LISP defines the reserved transport's factory, and
;;; EXECUTION-PIPELINE.LISP defines the dispatch logger; the registry view
;;; constructor below calls both.  These declarations are the forward references
;;; that keep the files separate — see the header.
(declaim (ftype function create-run-code-tool))
(declaim (ftype function shape-dispatch-log))

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +run-code-name+ "run_code"
  "The model-facing name of the PTC mode tool.

A parameter rather than a constant: SBCL compares a constant's new value with the
old one by EQL when it reloads a fasl, and two strings built from the same text are
never EQL, so a string constant cannot be reloaded.  See EIKONAL.HARNESS.CORE.SYSTEM-PROMPT's
+PERSONA-PREFIX-SECTION+ for the same note.")

(defconstant +tool-runtime-service-name+ 'tools
  "The name the registry registers under, as a context key.

See EIKONAL.HARNESS.CORE.SESSION's +SESSIONS-SERVICE-NAME+ for why this is a symbol rather
than the original's string: a consumer resolves the service by the name it was
registered under.")

(defparameter +tool-aborted+ "ABORTED"
  "Canonical error code for cancellation after a tool body was invoked.")

(defparameter +tool-aborted-before-dispatch+ "ABORTED_BEFORE_DISPATCH"
  "Canonical error code for cancellation before a tool body was invoked.")

(defparameter +unknown-tool-code+ "UNKNOWN_TOOL"
  "Canonical code for a call naming a tool the caller cannot reach.")

(defparameter +invalid-tool-output-code+ "INVALID_TOOL_OUTPUT"
  "Canonical code for a body or policy value that violates its declared output.")

(defparameter +code-run-failed-code+ "CODE_RUN_FAILED"
  "Canonical code for a PTC program that did not complete successfully.")

(defparameter +tool-presentation-modes+ '(:native :ptc)
  "Every presentation mode, for option advertisement and runtime validation.

Upstream 0.2.1 removed the mixed `both' mode: a composition presents every tool
natively or collapses the visible set to the `run_code' transport, and the
intermediate state had no distinct behavior to keep — under `both' the collapse
section rendered empty and direct calls executed, which is `native' with an extra
schema entry for the transport.")

(defparameter +ptc-sdk-languages+ '("typescript" "python")
  "The languages PTC mode ships a presentation for.

Both per-language tables — this file's SDK renderers and PTC.LISP's `run_code'
flavors — are checked against this list, so a language added to one and not the
other is caught by a test instead of waiting for a runtime that reports it.")

(defparameter +tool-execution-modes+ '(:parallel :exclusive)
  "The two scheduling modes, as keywords.")

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(define-harness-error tool-not-found-error (harness.error)
    (:dynamic-code t
     :documentation
   "A call naming a tool the caller cannot reach.

The original raises this through the executor for an invisible name, and carries
the code UNKNOWN_TOOL so retry, sandbox and replay code can distinguish it from a
tool body's own failure.  A REACHABLE-FROM route is attached when the name IS
visible and only the presentation denies calling it directly."))

(defun make-tool-not-found-error (tool-name &optional reachable-from)
  "Build one TOOL-NOT-FOUND-ERROR for TOOL-NAME.

REACHABLE-FROM, when supplied, is appended after a colon: it names how the model
reaches the tool instead, which is what turns a dead end into a correction."
  (make-condition 'tool-not-found-error
                  :code +unknown-tool-code+
                  :message (if reachable-from
                               (format nil "unknown tool ~s: ~a" tool-name reachable-from)
                               (format nil "unknown tool ~s" tool-name))))

(define-harness-error tool-output-error (harness.error)
    (:dynamic-code t
     :documentation
     "A tool body or post-policy value that violates the tool's declared output.

VIOLATIONS holds the schema diagnostics in validation order, so a caller can
report them without parsing the message.")
  (violations :initarg :violations :reader tool-output-error-violations))

(defun make-tool-output-error (tool-name violations)
  "Build one TOOL-OUTPUT-ERROR for TOOL-NAME from VIOLATIONS."
  (make-condition 'tool-output-error
                  :code +invalid-tool-output-code+
                  :violations violations
                  :message (format nil "tool ~s returned invalid output: ~{~a~^; ~}"
                                   tool-name violations)))

(define-harness-error code-run-failed-error (harness.error)
    (:dynamic-code t
     :documentation
     "A `run_code' program that failed — an exception, a budget expiry, an abort, or
substrate death.

The pipeline converts this into a structured `isError' result whose text carries
the failure kind plus the captured output, so the model can self-correct."))

(defun make-code-run-failed-error (message)
  "Build one CODE-RUN-FAILED-ERROR carrying MESSAGE."
  (make-condition 'code-run-failed-error
                  :code +code-run-failed-code+
                  :message message))

;;; ---------------------------------------------------------------------------
;;; Reading an arbitrary thrown value
;;; ---------------------------------------------------------------------------

(defun %error-message (value)
  "Best-effort human-readable message from an arbitrary thrown VALUE.

A HARNESS.ERROR reports its message; any other condition reports itself; and
anything else — a string, a keyword, a plist with a `:MESSAGE' — renders through
PRINC-TO-STRING.  Total by construction, where the original arms a `catch' around
`instanceof', a property read and a string coercion because a hostile thrown
object can trap each."
  (cond ((typep value 'harness.error) (harness.error.message value))
        ((typep value 'condition) (princ-to-string value))
        ((and (consp value) (stringp (getf value :message))) (getf value :message))
        (t (princ-to-string value))))

(defun %error-info (value)
  "The structured `(:NAME TEXT :CODE TEXT)' for a HARNESS.ERROR, else NIL.

The name is the condition class, which is this port's spelling of the original's
`Error.name' — see LLM's error unit for the convention.  It is a lowercase string
because the info rides the durable result: a class name is a symbol, a symbol has
no JSON spelling, and a durable projection that carried one could not be
materialized at all."
  (when (typep value 'harness.error)
    (list :name (string-downcase (class-name (class-of value)))
          :code (harness.error.code value))))

(defun %failure-message-from-content (content)
  "Derive one failure message from policy feedback CONTENT.

Every text block contributes its text and every other block a bracketed type
name, joined with newlines; an empty rendering falls back to the canonical
blocked-by-policy sentence."
  (let ((text (format nil "~{~a~^~%~}"
                      (loop for block across content
                            collect (if (eq (content-block-type block) :text)
                                        (content-block-text block)
                                        (format nil "[~(~a~) content]"
                                                (content-block-type block)))))))
    (if (plusp (length text)) text "tool result blocked by post-execute policy")))

;;; ---------------------------------------------------------------------------
;;; Materializing a canonical value
;;; ---------------------------------------------------------------------------

(defgeneric tool-value->json (value)
  (:documentation
   "Convert a tool body's VALUE to the lossless JSON value the registry stores.

The default is identity: a tool that returns a string, plist, or vector already
speaks the wire model.  A tool with a domain object returns that object and
specializes this generic; the registry converts exactly once, before schema
validation, rendering, presentation projection, and materialization, so every
later stage sees the JSON value and the object itself never reaches the durable
log.  A conversion that is not lossless is refused by the snapshot, not here.")
  (:method ((value t)) value))

(defun %snapshot-tool-value (tool-name candidate)
  "Snapshot CANDIDATE as lossless JSON, or signal the canonical output failure.

The original arms a `catch' because `snapshotJsonValue' can throw on a value it
cannot walk; here a snapshot is total and answers `(values nil nil)' for a lossy
value, so the two failure routes collapse into one check.  The presence flag is
what tells a refused value from a legal false, which reads as NIL too and which a
tool body may well return."
  (multiple-value-bind (detached present)
      (snapshot-json-value (tool-value->json candidate))
    (if present
        detached
        (error (make-tool-output-error tool-name (list "value is not lossless JSON"))))))

(defun %projection-error (tool-name projector condition)
  "Convert one projector exception into the canonical invalid-output failure.

PROJECTOR is `\"render\"' or `\"presentationMeta\"', named so a failing tool can
tell the two apart."
  (make-tool-output-error
   tool-name
   (list (format nil "output.~a failed: ~a" projector (%error-message condition)))))

(defun %project (tool-name projector projector-fn arguments value)
  "Run one output projector and snapshot its answer, answering two values.

The pair is the original's two nested arms: its caller wraps the projector call
and `snapshotProjection' wraps the snapshot, and both rethrow a ToolOutputError
untouched while converting everything else into the canonical failure."
  (handler-case
      (multiple-value-bind (detached present) (snapshot-json-value (funcall projector-fn arguments value))
        (unless present
          (error (make-tool-output-error
                  tool-name
                  (list (format nil "output.~a returned non-lossless JSON" projector)))))
        (values detached t))
    (tool-output-error (condition) (error condition))
    (error (condition) (error (%projection-error tool-name projector condition)))))

(defun %materialize-presentation (candidate)
  "Snapshot and freeze one durable tool-result projection, or refuse lossy data.

`:ADDITIONAL-CONTEXTS' carries in-memory message objects, which are not part of
the durable JSON presentation: they are handed to the agent loop as objects by
design.  The JSON round trip therefore covers every other member, and the
contexts are re-attached unchanged after the snapshot."
  (let ((contexts (json-object-field candidate :additional-contexts))
        (presentp (member :additional-contexts candidate)))
    (multiple-value-bind (detached present)
        (snapshot-json-value
         (if presentp
             (loop for (key value) on candidate by #'cddr
                   unless (eq key :additional-contexts)
                     append (list key value))
             candidate))
      (if present
          (let ((frozen (deep-freeze detached)))
            (if presentp
                (append frozen
                        (cons :additional-contexts (cons contexts nil)))
                frozen))
          (error 'tool-result-not-lossless-error)))))

;;; ---------------------------------------------------------------------------
;;; The escalation bridge
;;; ---------------------------------------------------------------------------

(defclass %tools-escalation-approver (eikonal.harness.sandbox.sandbox:escalation-approver)
  ((service :initarg :service :reader %tools-escalation-approver-service))
  (:documentation
   "The ESCALATION-APPROVER an approval service satisfies structurally upstream.

`escalationApprover' is a TypeScript interface with one `request' member, so the
approval service satisfies it with no import in either direction.  EIKONAL.HARNESS.SANDBOX
left this abstract class in its place and documented that a tool layer's approval
object satisfies it by subclassing, which is what this adapter does: it forwards
each request to the approval service's own request path, so the audit pair and
the policy gate stay in one owner."))

(defmethod eikonal.harness.sandbox.sandbox:escalation-approver-request
    ((approver %tools-escalation-approver) request)
  "Forward one escalation approval request to the wrapped approval service."
  (eikonal.harness.interaction.user-approval:approval-service-request
   (%tools-escalation-approver-service approver) request))

(defun %escalation-approver (service)
  "The approval SERVICE as an ESCALATION-APPROVER, or NIL without one."
  (and service (make-instance '%tools-escalation-approver :service service)))

;;; ---------------------------------------------------------------------------
;;; Presenting a canonical JSON value
;;; ---------------------------------------------------------------------------

(defparameter +json-indent+ "  "
  "Two-space JSON presentation, matching the shallow `run_code' text contract.")

(defparameter +max-json-indent-chars+ 10
  "The total indentation, in characters, past which subtrees render compact.

ECMAScript caps `JSON.stringify`'s `space' string at ten characters; capping the
TOTAL indentation as well compacts deeper subtrees, which keeps formatted output
linear in the canonical JSON size instead of quadratic in its depth.")

(defun %json-indent (depth)
  "DEPTH levels of the two-space JSON indent."
  (make-string (* depth (length +json-indent+)) :initial-element #\Space))

(defun %json-compact-p (depth compact)
  "Whether a container at DEPTH renders without indentation.

COMPACT is the enclosing container's answer, which every subtree inherits; the
depth test is the cap that keeps the rendering linear."
  (or compact (> (* (1+ depth) (length +json-indent+)) +max-json-indent-chars+)))

(defun %json-separator (index child compact)
  "The text introducing array item INDEX, whose children indent to CHILD."
  (if compact
      (if (zerop index) "" ",")
      (format nil "~a~a"
              (if (zerop index) (string #\Newline) (format nil ",~%"))
              (%json-indent child))))

(defun %json-key-separator (index child compact key)
  "The text introducing object entry KEY at index INDEX, whose value indents to CHILD."
  (if compact
      (format nil "~a~a:" (if (zerop index) "" ",") (json-stringify key))
      (format nil "~a~a~a: "
              (if (zerop index) (string #\Newline) (format nil ",~%"))
              (%json-indent child)
              (json-stringify key))))

(defun %render-json-value (value)
  "Render one non-string JSON VALUE for the model-facing result text.

Iterative, like the original: a work list of pending text and pending values
keeps a deeply nested value from exhausting the call stack, and the indentation
cap keeps the rendering linear.  Scalars go through the JSON writer, so the text
spells a value exactly as the wire does — including the port's own spelling of a
negative zero."
  (with-output-to-string (out)
    (let ((tasks (list (list :value value 0 nil))))
      (loop while tasks
            for task = (pop tasks)
            do (if (eq (car task) :text)
                   (write-string (second task) out)
                   (let ((value (second task))
                         (depth (third task))
                         (compact (fourth task)))
                     (cond
                       ;; A scalar: JSON has one spelling for it, the writer's.
                       ;; NIL is false, T is true, and the symbol NULL is null.
                       ((or (null value) (eq value t) (json-null-p value)
                            (stringp value) (numberp value))
                        (write-string (json-stringify value) out))
                       ((is-plain-json-array value)
                        (write-char #\[ out)
                        (if (zerop (length value))
                            (write-char #\] out)
                            (let ((inner (%json-compact-p depth compact))
                                  (child (1+ depth)))
                              (push (list :text (if inner
                                                    "]"
                                                    (format nil "~%~a]" (%json-indent depth))))
                                    tasks)
                              (loop for index from (1- (length value)) downto 0
                                    do (push (list :value (aref value index) child inner) tasks)
                                       (push (list :text (%json-separator index child inner)) tasks)))))
                       (t
                        (let ((entries (%object-entries value)))
                          (write-char #\{ out)
                          (if (null entries)
                              (write-char #\} out)
                              (let ((inner (%json-compact-p depth compact))
                                    (child (1+ depth)))
                                (push (list :text (if inner
                                                      "}"
                                                      (format nil "~%~a}" (%json-indent depth))))
                                      tasks)
                                (loop for index from (1- (length entries)) downto 0
                                      for entry = (nth index entries)
                                      do (push (list :value (cdr entry) child inner) tasks)
                                         (push (list :text (%json-key-separator
                                                            index child inner (car entry)))
                                               tasks)))))))))))))

(defun render-value (value)
  "Render one present program completion VALUE for the model-facing result text.

A string root renders as itself, without JSON quoting; everything else goes
through the pretty printer."
  (if (stringp value) value (%render-json-value value)))

;;; ---------------------------------------------------------------------------
;;; Spelling one closed vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  "The characters STRING-TRIM strips where the original calls `trim()'.

JavaScript trims a wider class, including the Unicode space characters.  A
`run_code' description made only of those is treated the same way by both — as
blank — which is the outcome the original reaches.  A private copy, kept in step
with the one `eikonal.harness.sandbox.sandbox' holds, as this port keeps JS-NUMBER-P in step
between its own copies.")

(defun %mode-name (mode)
  "MODE spelled the way a model-facing text shows it: its lowercase name.

A keyword is this port's spelling of a closed mode vocabulary, and every text the
original interpolates a mode into spells it lowercase.  A string passes through,
so a caller holding the wire spelling and one holding the keyword agree."
  (string-downcase (string mode)))

(defun %mode-keyword (name)
  "NAME as one of this port's keyword modes, so the escalation ladder can match it.

The tool schema advertises the wire spelling — the model sends \"workspace-write\"
— while the ladder, the policy plists, and the runtime seam all speak keywords."
  (intern (string-upcase (string name)) :keyword))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list ;; No `:mode' and no `:max-parallel-sub-calls': the execution form and its
         ;; overlap cap belong to the tool-executor row a composition mounts, and
         ;; 0.2.1-rc.3 refuses both fields at load time.
         :max-tool-retry-attempts
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-natural) 0)
          1)))
  "The plugin's configuration shape: the retry budget.

The execution form is the executor a composition mounts, so `MODE' is not stated
here; `MAX-PARALLEL-SUB-CALLS' belongs to the PTC executor's own configuration.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the service's CONFIG slot.

0.2.1-rc.3 removed the `mode' field and moved the overlap cap to the PTC executor,
and the schema no longer declares either.  The parser keeps undeclared keys, so a
deployment that still writes them is refused here instead of loading with a
silently ignored answer."
  (when (member :mode config)
    (error 'removed-tool-config-error :field "mode"))
  (when (member :max-parallel-sub-calls config)
    (error 'removed-tool-config-error :field "maxParallelSubCalls"))
  (schemastery:schema-validate +config-schema+ config))

(defun %resolve-max-parallel-sub-calls (value)
  "VALUE as the run's overlap cap, or the canonical refusal.

The original resolves this at the owning config boundary because a direct
construction — a test's `new ToolRuntime(ctx)' — never passes through the
Loader's schema, so the bound has to hold on that path too."
  (let ((max (or value 10)))
    (unless (and (integerp max) (plusp max))
      (error 'max-parallel-sub-calls-error))
    max))

(defun tool-runtime-max-parallel-sub-calls (registry)
  "REGISTRY's overlap cap for one program's sub-dispatch calls."
  (%max-parallel-sub-calls registry))

(defun tool-runtime-set-max-parallel-sub-calls (registry value)
  "Set REGISTRY's overlap cap to VALUE, refusing a non-positive integer.

The cap is the PTC executor's configuration now: the tools row no longer accepts
it, and a deployment that mounts PTC states it on that row.  A direct construction
still goes through the same bound, which is why the check lives here rather than
in the loader's schema."
  (setf (%max-parallel-sub-calls registry) (%resolve-max-parallel-sub-calls value)))

;;; ---------------------------------------------------------------------------
;;; One scope's registry contribution
;;; ---------------------------------------------------------------------------

(defstruct (%tool-layer (:constructor %make-tool-layer
                                       (scope tools conditions restrictions guards mode)))
  "One scope's complete tool-registry contribution.

TOOLS is a named table, so a duplicate name earns the diagnostic SCOPE deserves
and the undo removes exactly the insertion it made.  RESTRICTIONS and GUARDS are
anonymous tables: two identical filters stay two registrations, each independently
liftable.  MODE is the presentation this scope's agent declared for itself,
shadowing the deployment default; one cell rather than an entry table, because two
answers to \"which form does the model see\" is a contradiction, not a merge.

CONDITIONS holds the `when' of a registration that stated one, keyed by tool name.
It lives beside TOOLS rather than inside the definition because availability is a
property of the REGISTRATION — one agent's deployment may gate a tool while
another mounts the same definition unconditionally."
  (scope nil)
  (tools nil)
  (conditions nil)
  (restrictions nil)
  (guards nil)
  (mode nil))

(defun make-tool-layer (scope)
  "One registry contribution for SCOPE — a key, or NIL for the global layer."
  (%make-tool-layer
   scope
   (make-named-entries
    (lambda (name)
      (format nil "tool ~s is already registered~a" name
              (if (null scope)
                  " (for a per-agent variant, register through that agent's `agent.ctx` instead)"
                  " in this scope"))))
   (make-hash-table :test #'equal)
   (make-anonymous-entries)
   (make-anonymous-entries)
   nil))

(defmethod layer-empty-p ((layer %tool-layer))
  "Return T when LAYER owns nothing, so its scope can be reclaimed."
  (and (named-entries-empty-p (%tool-layer-tools layer))
       (anonymous-entries-empty-p (%tool-layer-restrictions layer))
       (anonymous-entries-empty-p (%tool-layer-guards layer))
       (null (%tool-layer-mode layer))))

(defun %layer-admits-p (layer name)
  "Whether every compiled restriction in LAYER admits the global tool NAME.

A stated `:ALLOW' holding no name admits nothing, which is what the original's
compiled empty Set does; an absent one admits everything."
  (loop for filter in (anonymous-entries-values (%tool-layer-restrictions layer))
        always (and (or (not (%stated-p filter :allow))
                        (member name (getf filter :allow) :test #'equal))
                    (or (not (%stated-p filter :deny))
                        (not (member name (getf filter :deny) :test #'equal))))))

(defun %layer-guard-reason (layer exec)
  "The first monotonic denial LAYER's live guards answer for EXEC.

The pass is LIVE: a guard that registers a further guard while it runs is reached
by it, which is the original's live iterator.  A single snapshot reader is not
enough — the table's own reader answers a detached alist — so the newest list is
re-read before every step and the next unvisited position is taken from it, the
same shape EIKONAL.HARNESS.CORE.SYSTEM-PROMPT's variable loop uses."
  (let ((table (%tool-layer-guards layer))
        (index 0))
    (loop
      (let ((guard (nth index (anonymous-entries-values table))))
        (unless guard (return nil))
        (let ((reason (funcall guard exec)))
          (when reason (return reason)))
        (incf index)))))

(defun %alist-set (alist name value)
  "ALIST with NAME bound to VALUE, an entry already present rewritten in place.

The original's `Map.set': a name already present keeps the position it was first
seen at, which is what makes one scope's visible order stable when a nearer scope
shadows a farther scope's value."
  (let ((existing (assoc name alist :test #'equal)))
    (if existing
        (progn (setf (cdr existing) value) alist)
        (append alist (list (cons name value))))))

;;; ---------------------------------------------------------------------------
;;; Reading a tool definition
;;; ---------------------------------------------------------------------------
;;; A definition is a plist keyed by the wire field names — the same shape the SDK
;;; projections read — so every reader goes through the wire-object reader.  The
;;; two members that may be lazily resolved carry a function under their own key
;;; instead of a literal (see the file header).

(defun %tool-name (tool)
  "TOOL's model-facing name."
  (%field tool "name"))

(defun %tool-description (tool)
  "TOOL's model-facing description, through its source function when it has one."
  (let ((source (%field tool "description-source")))
    (if source (funcall source) (%field tool "description"))))

(defun %tool-parameters (tool)
  "TOOL's model-facing parameter schema, through its source function when it has one."
  (let ((source (%field tool "parameters-source")))
    (if source (funcall source) (%field tool "parameters"))))

(defun %tool-output (tool)
  "TOOL's canonical output declaration."
  (%field tool "output"))

(defun %tool-execute (tool)
  "TOOL's body, called with the parsed arguments and the run context."
  (%field tool "execute"))

(defun %tool-project-content (tool)
  "TOOL's execution-prepared content transform, or NIL when it declares none."
  (%field tool "project-content"))

(defun %tool-finalize-content (tool)
  "TOOL's last-mile content transform, or NIL when it declares none."
  (%field tool "finalize-content"))

(defun %tool-is-concurrency-safe (tool)
  "TOOL's overlap classifier, or NIL when it declares none."
  (%field tool "is-concurrency-safe"))

(defun %output-schema (output)
  "OUTPUT's canonical JSON Schema."
  (%field output "schema"))

(defun %output-render (output)
  "OUTPUT's model-facing projection."
  (%field output "render"))

(defun %peek-service (ctx name)
  "The deployment's service NAME, or NIL when there is none.

The two seams this registry consumes opportunistically — a PTC runtime, an
approval channel, a sandbox policy — are deliberately NOT in its inject list:
upstream says an inject entry would hold `tools' and every tool plugin behind it
hostage to a capability existing even under `mode: native'.  The original reads
them with `ctx.get(...)', which resolves through the isolate, where a sibling
plugin's service is visible from every context.

A lookup here is scoped to the READING plugin's fiber chain, so the read is made
from the root context — the one context from which a deployment-wide service is
visible, and the context EIKONAL.HARNESS.CORDIS.TIMER reaches for the same reason.  The root
answers NIL for a name it cannot resolve rather than signalling, which is exactly
the original's `undefined'."
  (cordis:context-get (cordis:context-root ctx) name))

;;; ---------------------------------------------------------------------------
;;; Normalizing a binding call's arguments
;;; ---------------------------------------------------------------------------

(defun %json-normalize-args (value)
  "Snapshot one binding call's argument, answering (:DISPATCHED X :LOGGED X).

The detached value is snapshotted a second time for the log, so a tool that
mutates its own arguments cannot desync the durable record from what it received.
The two are byte-identical JSON and separate conses, which is what the original's
two `snapshotJsonValue' calls buy without structured clone's nesting limit."
  (multiple-value-bind (snapshot present) (snapshot-json-value value)
    (unless present
      (error 'tool-arguments-not-lossless-error))
    (multiple-value-bind (logged logged-present) (snapshot-json-value snapshot)
      (unless logged-present
        (error 'tool-arguments-not-detachable-error))
      (list :dispatched snapshot :logged logged))))

;;; ---------------------------------------------------------------------------
;;; Result plumbing
;;; ---------------------------------------------------------------------------

(defun %contexts (value)
  "VALUE as a general vector of additional contexts.

An array is a VECTOR in this port, so a caller — or a pipeline listener — that
hands over a list is normalized here rather than reaching a durable projection as
a cons chain, which the lossless walk would read as an object and refuse."
  (cond ((null value) (vector))
        ((vectorp value) value)
        (t (coerce value 'vector))))

(defun %merge-contexts (first second)
  "The additional contexts of FIRST followed by those of SECOND, as a vector."
  (coerce (append (coerce (%contexts first) 'list) (coerce (%contexts second) 'list))
          'vector))

(defun %with-field (plist key value)
  "A copy of PLIST with KEY bound to VALUE, an existing entry dropped.

The original spreads an overwritten member into a fresh object; a plist read by
GETF would answer the first of two equal keys, so the old entry has to go."
  (let ((copy (loop for (name item) on plist by #'cddr
                    unless (eq name key)
                      append (list name item))))
    (append copy (list key value))))

(defun %error-result (error)
  "The canonical failed result for an arbitrary thrown ERROR."
  (let ((info (%error-info error))
        (message (%error-message error)))
    (list :content (vector (list :type :text :text (format nil "Error: ~a" message)))
          :is-error t
          :error (list* :message message
                                (when info (list :info info))))))

(defun %aborted-result (message code prior)
  "The canonical cancellation result for MESSAGE and CODE, keeping PRIOR's contexts.

The info's name is the literal `\"AbortError\"' — see the file header for why the
one member upstream writes by hand is not derived from a condition here."
  (let ((additional (%contexts
                     (and prior
                          (tool-result-additional-contexts
                           (tool-result-from-plist prior))))))
    (list* :content (vector (list :type :text :text (format nil "Error: ~a" message)))
           :is-error t
           :error (list :message message
                        :info (list :name "AbortError" :code code))
           (when (plusp (length additional))
             (list :additional-contexts additional)))))

(defun tool-aborted-result (&optional prior)
  "Canonical result when cancellation supersedes success after body invocation."
  (%aborted-result "tool call aborted" +tool-aborted+ prior))

(defun tool-aborted-before-dispatch-result (&optional prior)
  "Canonical result when cancellation prevents tool body invocation."
  (%aborted-result "tool call aborted before dispatch" +tool-aborted-before-dispatch+ prior))

(defstruct (fused-signal (:constructor %make-fused-signal (signal dispose)))
  "One dispatch's fused cancellation: the signal and the quiescence disposer."
  (signal nil :read-only t)
  (dispose nil :read-only t))

(defun %fuse-tool-signals (caller wrapper)
  "Fuse caller and wrapper cancellation, answering a FUSED-SIGNAL.

The original avoids nesting `AbortSignal.any' so the relay is dispatch-scoped and
its listeners are removed when the work settles; the same relay is built here on
the port's own signal, and the disposer is what reaches that quiescence."
  (if (eq caller wrapper)
      (%make-fused-signal caller (lambda () nil))
      (let ((fused (make-abort-signal))
            (unsubscribes '())
            (listening nil))
        (labels ((dispose ()
                   (when listening
                     (setf listening nil)
                     (dolist (unsubscribe unsubscribes) (funcall unsubscribe))
                     (setf unsubscribes '())))
                 (abort-from (source)
                   (abort-signal-abort fused (abort-signal-reason source))
                   (dispose)))
          (cond ((abort-signal-aborted-p wrapper) (abort-from wrapper))
                ((abort-signal-aborted-p caller) (abort-from caller))
                (t (setf listening t)
                   (setf unsubscribes
                         (list (abort-signal-listen caller (lambda (reason) (declare (ignore reason)) (abort-from caller)))
                               (abort-signal-listen wrapper (lambda (reason) (declare (ignore reason)) (abort-from wrapper)))))))
          (%make-fused-signal fused #'dispose)))))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has aborted, the original's `throwIfAborted'."
  (when (abort-signal-aborted-p signal)
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition) (error reason) (error "~a" reason)))))

