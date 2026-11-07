;;;; index.lisp --- the tool registry, its execution pipeline, and the PTC bridge
;;;;
;;;; Port of @deepseek-ai/dsh-tools (src/index.ts and src/ptc.ts).  The registry
;;;; is a Cordis service: it owns the tool registrations, resolves one visibility
;;;; view per scope, executes calls through a six-listener waterfall pipeline,
;;;; and builds the reserved `run_code` transport that presents a whole
;;;; deployment as one program-running tool.
;;;;
;;;; index.ts and ptc.ts are one file here.  The two upstream modules import each
;;;; other — ptc.ts reads the registry's staged scheduler and its `executionMode'
;;;; and `schemas', while index.ts builds its reserved transport through ptc.ts's
;;;; `createRunCodeTool' factory — which ES modules resolve and a serially
;;;; compiled ASDF system cannot express without a forward declaration this port
;;;; does not use.  The seam is a parameter in both directions: the factory takes
;;;; the registry, and the registry's constructor never touches it.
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

;;; ---------------------------------------------------------------------------
;;; The registry
;;; ---------------------------------------------------------------------------

(cordis:defservice tool-runtime (cordis:service)
    ((deferred-contexts :initform nil :accessor %deferred-contexts)
     (concluding-executions :initform nil :accessor %concluding-executions)
     (cancellation-states :initform nil :accessor %cancellation-states)
     (content-finalizers :initform nil :accessor %content-finalizers)
     (content-projectors :initform nil :accessor %content-projectors)
     (canonical-results :initform nil :accessor %canonical-results)
     (layers :initform nil :accessor %layers)
     (executor :initform nil :accessor %executor)
     (executor-explicit :initform nil :accessor %executor-explicit)
     (default-mode :initform :native :accessor %default-mode)
     (max-parallel-sub-calls :initform 10 :accessor %max-parallel-sub-calls)
     ;; Per-deployment retry budget; see RECOVERY.LISP.  A global special keeps
     ;; the restart's default reachable from a caller outside the registry, but
     ;; the registry's value is what the retry restart consults.
     (max-retry-attempts :initform 1 :accessor %max-retry-attempts)
     ;; The automatic recovery policy: called with the original condition and
     ;; the execution before TOOL-CALL-FAILED is signalled.  The default retries
     ;; only a tool that declared the failure retryable; NIL disables automation
     ;; and leaves the restarts to an explicit handler.
     (recovery-policy :initform #'retry-declared-tool-failure :accessor %recovery-policy)
     (transport :initform nil :accessor %transport))
  :config #'validate-config
  :provide +tool-runtime-service-name+
  :inject (list +system-prompt-service-name+)
  :documentation
  "Tool registry and execution pipeline, registered as the `tools' service.

Scoped registrations shadow globals; one visibility resolver feeds presentation,
lookup, and dispatch.  The prompt registry is a mandatory injection because every
deployment registers at least the native wire provider, and a non-native mode
registers two sections besides.")

(defun tool-runtime-max-retry-attempts (registry)
  "REGISTRY's retry budget: how many times RETRY-TOOL-CALL may rerun a body."
  (%max-retry-attempts registry))

(defun tool-runtime-recovery-policy (registry)
  "REGISTRY's automatic recovery policy, or NIL when it has none.

The policy is called with a body failure's original condition and the execution
before TOOL-CALL-FAILED is signalled.  It may invoke any of the recovery restarts;
returning NIL lets the signal reach ordinary handlers and then the canonical error
result.  See RECOVERY.LISP."
  (%recovery-policy registry))

(defun (setf tool-runtime-recovery-policy) (policy registry)
  "Replace REGISTRY's automatic recovery policy.

NIL disables automation without disabling the restarts: a handler bound around
TOOL-RUNTIME-EXECUTE can still invoke them.  The default policy retries only a
tool that declared the failure retryable."
  (setf (%recovery-policy registry) policy))

(defmethod print-object ((registry tool-runtime) stream)
  "Print REGISTRY as its presentation mode and whether automation is on."
  (print-unreadable-object (registry stream :type t :identity t)
    (format stream "mode=~(~a~) recovery=~(~a~)"
            (%default-mode registry)
            (if (%recovery-policy registry) :on :off))))

(defmethod describe-object ((registry tool-runtime) stream)
  "Describe REGISTRY's mode, recovery policy, and global tool names for the REPL."
  (format stream "~&~a~%  mode: ~(~a~)~%  recovery: ~a~%  max parallel sub-calls: ~d~%"
          registry
          (%default-mode registry)
          (if (%recovery-policy registry) "on" "off")
          (%max-parallel-sub-calls registry))
  (when (%layers registry)
    (let ((names (loop for cell in (named-entries-entries
                                    (%tool-layer-tools
                                     (scoped-layers-global (%layers registry))))
                       collect (car cell))))
      (format stream "  global tools (~d): ~{~a~^, ~}~%" (length names) names))))

(defmethod initialize-instance :after ((registry tool-runtime) &key &allow-other-keys)
  "Build the layer store, cache the config, and wire the prompt contributions.

Every identity table is weak: an execution or a result nobody else holds must not
be kept alive by the registry's own bookkeeping, which is what the original's
WeakMap and WeakSet buy.

Every identity table is also synchronized: the dispatch stage runs on a worker
thread, and it records the canonical results and the concluding executions a
call produced, so the caller's thread and the worker reach the same table at
once."
  (let* ((ctx (cordis:service-ctx registry))
         (config (cordis:service-config registry))
         (prompts (cordis:context-get ctx +system-prompt-service-name+)))
    (setf (%deferred-contexts registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%concluding-executions registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%cancellation-states registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%content-finalizers registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%content-projectors registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%canonical-results registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%default-mode registry) :native
          (%max-parallel-sub-calls registry) 10
          (%max-retry-attempts registry)
          (or (getf config :max-tool-retry-attempts) 1)
          (%layers registry)
          (make-scoped-layers #'make-tool-layer
                              ;; The change notification is deliberately
                              ;; unfiltered: a global change concerns every
                              ;; agent's next assembly, so a scoped listener
                              ;; subscribing here sees every change.
                              (lambda () (cordis:context-emit ctx 'tools/change))))
    (system-prompt-tools prompts ctx
                         (lambda (context)
                           (wire-schemas registry
                                         (getf context :scope)
                                         (getf context :tool-set)))))
    ;; The PTC sections are registered by TOOL-RUNTIME-SET-EXECUTOR when a PTC
    ;; executor is selected, not here: the composition states the execution form,
    ;; and the registry follows it.
  nil)

;;; ---------------------------------------------------------------------------
;;; Presentation
;;; ---------------------------------------------------------------------------

(defparameter +ptc-only-instruction+
  (concatenate 'string
               "`" +run-code-name+ "` is the only tool you can call directly"
               " — a tool call naming any other tool fails. Reach every tool the"
               " SDK declares below from inside the program.")
  "The model-facing statement of the `ptc' collapse.

Names the consequence (the call fails) and the route (inside the program),
because a rule the model can only discover by being denied is one it corrects too
late.")

(defparameter +sdk-renderers+
  (list (cons "typescript" #'render-tools-sdk)
        (cons "python" #'render-tools-sdk-py))
  "Language → SDK-section renderer, checked against +PTC-SDK-LANGUAGES+.

The registry looks the loaded runtime's language up in this table when it
assembles the `tools:sdk' section under a non-native mode; a runtime whose
language has no entry fails the assembly loudly.  A table rather than a `case'
because both `run_code' schema flavors and this table index the same vocabulary,
so adding a backend language is one entry here and one there.  A hash table would
have no prototype to defend against, so the original's `Object.hasOwn' guard has
no counterpart to make.")

(defun %sdk-renderer (language)
  "The SDK-section renderer for LANGUAGE, or NIL when none is registered."
  (cdr (assoc language +sdk-renderers+ :test #'equal)))

(defun collapse-section (registry)
  "The prompt statement of the `ptc' executor collapse, as a section registration.

Registered wherever the SDK section is, and rendering empty outside an effective
`ptc'.  Every tool contributes its own guidance section naming its tool, none of
them qualify how that tool is reached, and they all render before the SDK; without
this the model reads a catalog of tools it is told to use and no statement that
only `run_code' may be called, so it emits a native call, receives `UNKNOWN_TOOL'
for a tool the prompt just declared, and concludes the deployment is
inconsistent.  `both' renders empty: native calls do execute there, so the rule
would be false."
  (let ((prompts (cordis:context-get (cordis:service-ctx registry) +system-prompt-service-name+)))
    (list :name "tools:ptc-only"
          :order (system-prompt-get-section-order prompts :ptc-only)
          ;; The SAME predicate the executor denies by, so the prompt cannot
          ;; state a rule the registry does not enforce.
          :text (lambda (context)
                  (if (eq (mode-for registry (getf context :scope)) :ptc)
                      +ptc-only-instruction+
                      "")))))

(defun sdk-section (registry)
  "The generated-SDK prompt section, as a section registration.

Registered globally by a PTC-mode deployment and per scope by PRESENT-AS.  The
body regenerates from the CALLING scope and renders empty for an agent presenting
natively — an agent that opted out under a PTC-mode deployment still sees the
global registration, and an empty section is dropped from the rendered prompt."
  (let ((prompts (cordis:context-get (cordis:service-ctx registry) +system-prompt-service-name+)))
    (list :name "tools:sdk"
          :order (system-prompt-get-section-order prompts :tools-sdk)
          :interpolate nil
          :text (lambda (context)
                  (let ((scope (getf context :scope)))
                    (if (eq (mode-for registry scope) :native)
                        ""
                        (let* ((runtime (require-ptc-runtime registry (mode-for registry scope)))
                               (render (%sdk-renderer (ptc-runtime-language runtime))))
                          (unless render
                            (error 'sdk-renderer-missing-error
                                   :language (ptc-runtime-language runtime)))
                          (funcall render (sdk-schemas registry scope (getf context :tool-set))
                                   :program-format (ptc-runtime-program-format runtime)))))))))

(defun mode-for (registry &optional scope)
  "The presentation one scope's agent sees: its own declaration, else the default.

Nearest scope wins along the chain, so a preset's standing declaration covers
every agent parented under it.  The mode decides what the model SEES, which is
exactly the class of fact the chain inherits."
  (dolist (layer (reverse (scoped-layers-chain-layers (%layers registry) scope))
                 (%default-mode registry))
    (let ((mode (%tool-layer-mode layer)))
      (when mode (return mode)))))

(defun require-ptc-runtime (registry mode)
  "Resolve the PTC runtime or signal the actionable misconfiguration error.

Read at use time — assembly or `run_code' execution — rather than through the
service's inject list: an inject entry would hold `tools' and every tool plugin
behind it hostage to a PTC runtime existing even under `mode: 'native''.  The
runtime language is checked against the renderer table here, so a language with no
renderer is refused at the same one place either way."
  (let ((runtime (%peek-service (cordis:service-ctx registry) +ptc-runtime-service-name+)))
    (unless runtime
      (error 'ptc-runtime-missing-error :mode (%mode-name mode)))
    (unless (%sdk-renderer (ptc-runtime-language runtime))
      (error 'unsupported-runtime-language-error
             :table "SDK renderer"
             :language (ptc-runtime-language runtime)
             :known (format nil "~{~s~^, ~}" (mapcar #'car +sdk-renderers+))))
    runtime))

(defun tool-runtime-transport-schema (registry)
  "The `run_code' transport's model-facing schema, built on first need.

Exported for the PTC executor, which owns the decision to present the transport but
not the transport itself: the factory lives here, beside the registry it closes
over, and the executor asks for what it must declare."
  (schema-of (require-ptc-transport registry) nil))

(defun require-ptc-transport (registry)
  "The reserved `run_code' transport, built on first need.

It never enters the global layer: a per-agent restriction must not remove it, and
a scoped registration must not shadow it.  The visibility resolver appends it
after resolving the filterable layers, and only for a scope whose mode presents
it.  Built lazily because which agents run a code mode is not known when the
service is constructed, and the transport is stateless beyond its closures."
  (or (%transport registry)
      (setf (%transport registry)
            (let ((ctx (cordis:service-ctx registry)))
              (create-run-code-tool
               registry
               (list
                :require-runtime (lambda () (require-ptc-runtime registry (%default-mode registry)))
                ;; Read at use time: an unmount mid-session degrades the ask to
                ;; a denial on the next call, as it does upstream.
                ;; The approval SERVICE is not an ESCALATION-APPROVER: the sandbox
                ;; seam declares that protocol as an abstract condition class a
                ;; tool layer satisfies by subclassing, so the raw service would
                ;; answer NO-APPLICABLE-METHOD for every escalation.  Wrap it, as
                ;; the filesystem and bash tools do.
                :peek-approver (lambda () (%escalation-approver
                                           (%peek-service ctx +approval-service-name+)))
                :peek-runtime (lambda () (%peek-service ctx +ptc-runtime-service-name+))
                :resolve-sandbox-policy
                (lambda (exec)
                  (let ((policy (%peek-service ctx +sandbox-policy-service-name+)))
                    (unless policy
                      (error 'sandbox-policy-missing-error))
                    (let ((agent (execution-agent (execution-from-plist exec))))
                      (sandbox-policy-resolve
                       policy
                       (if agent (list :session (agent-session agent)) '())))))
                :max-parallel (%max-parallel-sub-calls registry)
                :shape-dispatch-log (lambda (dispatch) (shape-dispatch-log registry dispatch))))))))

(defun tool-runtime-present-as (registry ctx mode)
  "Present CTX's scope tools in MODE instead of the deployment default.

Scoped only, and one declaration per scope: a process-global override would be
the `mode' config field instead.  Answers the exact disposer that restores the
deployment default.

CTX is the registering context — the port's answer for the original's traceable
`this.ctx`, which Cordis rebinds to the caller; see EIKONAL.HARNESS.CORE.SYSTEM-PROMPT for the
convention.  It is what decides both which scope hears the new presentation and
which fiber owns the registration."
  (when (null (scope-of ctx))
    (error 'present-as-unscoped-error))
  (let ((prompts (cordis:context-get ctx +system-prompt-service-name+))
        (restore (scoped-layers-effect
                  (%layers registry) ctx
                  (lambda (layer)
                    (let ((existing (%tool-layer-mode layer)))
                      (when existing
                        (error 'present-as-conflict-error
                               :mode (%mode-name mode) :existing (%mode-name existing)))
                      (setf (%tool-layer-mode layer) mode)
                      (lambda () (setf (%tool-layer-mode layer) nil))))
                  :label "tools.presentAs()"))
        (sections '()))
    (handler-case
        (unless (eq mode :native)
          ;; The SDK and collapse sections are per scope for the same reason the
          ;; mode is.  Under a deployment that already defaults to PTC mode this
          ;; shadows the global registration with an identical body, which costs
          ;; nothing and keeps one rule instead of a case analysis.
          (setf sections (list (system-prompt-section prompts ctx (collapse-section registry))
                               (system-prompt-section prompts ctx (sdk-section registry)))))
      (error (condition)
        (dolist (dispose sections) (funcall dispose))
        (funcall restore)
        (error condition)))
    (lambda ()
      (dolist (dispose (reverse sections)) (funcall dispose))
      (funcall restore)
      nil)))

;;; ---------------------------------------------------------------------------
;;; One scope's view
;;; ---------------------------------------------------------------------------

(defstruct (tool-view (:constructor %make-tool-view
                                    (&key visible known-names conditions
                                          restrictable-names)))
  "One scope's resolved registry facts, as an object rather than a plist.

VISIBLE is the admitted name-to-definition alist; KNOWN-NAMES is the surface before
restriction; CONDITIONS is the name-to-predicate alist; RESTRICTABLE-NAMES is the
hash table of names a restriction may hide.  The struct is internal: TOOL-RUNTIME-GET
and the other public entry points still answer definitions and names."
  (visible nil :read-only t)
  (known-names nil :read-only t)
  (conditions nil :read-only t)
  (restrictable-names nil :read-only t))

(defun view (registry &optional scope)
  "Resolve every registry fact one scope needs in one layer traversal.

The visible alist applies restrictions to the INHERITED surface, then the scope's
own registrations and the reserved transport; the other two answers retain the
pre-restriction facts the restriction and prompt-order checks need.

A restriction filters what a scope inherits — the global layer and every ancestor
layer on its chain — and never what its OWN layer registers.  That exemption is
what a per-child capability filter has to keep intact: the delegation runtime
registers a child's structured-output tool into the child's own layer, and a
filter naming the capabilities the child may use must not strip the machinery it
answers through."
  (let* ((layers (%layers registry))
         (chain (scoped-layers-chain-layers layers scope))
         (own (scoped-layers-peek layers scope))
         ;; Inherited surface, nearest ancestor last: a nearer scope's same-name
         ;; entry shadows a farther one's, and the global layer is the farthest.
         (inherited (named-entries-entries (%tool-layer-tools (scoped-layers-global layers)))))
    (dolist (layer chain)
      (unless (eq layer own)
        (dolist (cell (named-entries-entries (%tool-layer-tools layer)))
          (setf inherited (%alist-set inherited (car cell) (cdr cell))))))
    (let ((visible '())
          (known '())
          (conditions (loop for name being the hash-keys
                              of (%tool-layer-conditions (scoped-layers-global layers))
                              using (hash-value when)
                            collect (cons name when)))
          (restrictable (make-hash-table :test #'equal)))
      ;; Merged with the same shadowing rule as the definitions: a nearer layer's
      ;; registration decides whether the name is conditional, so re-registering a
      ;; name without `when' clears an inherited gate instead of inheriting it.
      (dolist (layer chain)
        (unless (eq layer own)
          (dolist (cell (named-entries-entries (%tool-layer-tools layer)))
            (setf conditions (%alist-set conditions (car cell)
                                         (gethash (car cell) (%tool-layer-conditions layer)))))))
      (dolist (cell inherited)
        (push (car cell) known)
        (setf (gethash (car cell) restrictable) t)
        ;; Restrictions intersect across the whole chain: any scope on it may
        ;; mask an inherited name for everything nested inside it.
        (when (every (lambda (layer) (%layer-admits-p layer (car cell))) chain)
          (push cell visible)))
      (setf visible (nreverse visible))
      ;; The scope's own registrations last, shadowing an inherited name and
      ;; outside the filter above.
      (when own
        (dolist (cell (named-entries-entries (%tool-layer-tools own)))
          (push (car cell) known)
          (setf visible (%alist-set visible (car cell) (cdr cell)))
          (setf conditions (%alist-set conditions (car cell)
                                       (gethash (car cell) (%tool-layer-conditions own))))))
      ;; Presentation infrastructure is resolved last and outside capability
      ;; filtering.  Per scope: a native agent must not find `run_code' in its
      ;; dispatch table because some other agent presents it.
      (unless (eq (mode-for registry scope) :native)
        (setf visible (%alist-set visible +run-code-name+ (require-ptc-transport registry))))
      (%make-tool-view :visible visible
                       :known-names (nreverse known)
                       :conditions conditions
                       :restrictable-names restrictable))))

(defun tool-runtime-get (registry name &optional scope)
  "The definition NAME resolves to for SCOPE, or NIL when none is visible.

Presenters pass the calling agent so the rendered card matches the definition
that actually executed; an omitted scope is the global view."
  (cdr (assoc name (tool-view-visible (view registry scope)) :test #'equal)))

;;; ---------------------------------------------------------------------------
;;; Step admission
;;; ---------------------------------------------------------------------------

(defstruct (resolved-tool-set (:constructor %make-resolved-tool-set))
  "One step's admitted registrations, shared by declarations and dispatch.

DEFINITIONS is the frozen name-to-definition alist RESOLVE produced; CLOSED-P is
set by DISPOSE once the step's batch has settled, after which VIEW answers nothing.
REGISTRY is retained so VIEW can re-check that each admitted name is still the
registration it admitted: a hot reload, an MCP reconnect, or a skill reload that
re-registers a tool mid-step must fail that step's unstarted calls instead of
running a body the step never approved.

The port freezes the surface at RESOLVE time rather than re-deriving it per call,
because there is no event loop interleaving registrations with a batch; the
identity re-check in VIEW is what preserves the original's rule that a removed
registration cannot be restored by a late condition result."
  (registry nil)
  (scope nil)
  (definitions nil)
  (closed-p nil))

(defun tool-runtime-resolve (registry context)
  "Resolve every conditional registration once for the step described by CONTEXT.

CONTEXT states `:agent', `:model-selection', and `:signal'; that plist is what each
registration's `when' receives.  Answers a RESOLVED-TOOL-SET holding the admitted
names, or signals TOOL-ACTIVATION-ERROR when a condition fails — a failure ends the
turn rather than silently dropping the tool.

The port's cancellation is a polled signal rather than a thrown one, so this
evaluates every condition; a step that observes an abort afterwards discards the set
without dispatching.  Conditions are expected to be cheap synchronous predicates."
  (let* ((agent (getf context :agent))
         (cells (tool-view-visible (view registry agent)))
         (conditions (tool-view-conditions (view registry agent)))
         (admitted '()))
    (dolist (cell cells)
      (let* ((name (car cell))
             (when (cdr (assoc name conditions :test #'equal))))
        (when (or (null when)
                  (handler-case (funcall when context)
                    (error (cause)
                      (error 'tool-activation-error :name name :cause cause))))
          (push cell admitted))))
    (%make-resolved-tool-set :registry registry
                             :scope agent
                             :definitions (nreverse admitted))))

(defun resolved-tool-set-view (set scope)
  "The registrations SET admits for SCOPE, after re-checking they still exist.

Answers an alist, empty when SET is closed or when SCOPE is not the agent it was
resolved for — admission is per-step and per-agent, never inherited."
  (if (or (resolved-tool-set-closed-p set)
          (not (eq scope (resolved-tool-set-scope set))))
      '()
      (let ((current (tool-view-visible
                      (view (resolved-tool-set-registry set) scope))))
        (loop for cell in (resolved-tool-set-definitions set)
              when (eq (cdr cell) (cdr (assoc (car cell) current :test #'equal)))
                collect cell))))

(defun resolved-tool-set-dispose (set)
  "Close SET after its step's batch settles; later VIEW answers nothing."
  (setf (resolved-tool-set-closed-p set) t)
  nil)

(defun tool-runtime-executable (registry name &optional scope tool-set)
  "The definition a call may execute, or NIL when it must fail as an unknown tool.

With a step's admitted SET, the set decides.  Without one, only an unconditional
registration is executable: a conditional tool called outside a model step has no
admission to run under, which is the original's `UNKNOWN_TOOL' answer."
  (if (and tool-set (not (resolved-tool-set-closed-p tool-set)))
      (cdr (assoc name (resolved-tool-set-view tool-set scope) :test #'equal))
      (let ((conditions (tool-view-conditions (view registry scope))))
        (unless (cdr (assoc name conditions :test #'equal))
          (tool-runtime-get registry name scope)))))

(defun %collapses-p (registry name scope nested)
  "Whether the `ptc' collapse denies a MODEL-DIRECT call naming NAME.

Only the reserved transport may be named; a nested sub-dispatch bypasses the
collapse.  One home for the security-relevant predicate, shared by
RESOLVE-EXECUTION and CREATE-EXECUTION so the two cannot drift apart.  Resolved
through MODE-FOR, never the deployment default: an agent given `ptc' by a preset
under a native deployment is the composition this exists for, and reading the
default would leave exactly that agent uncollapsed — announcing one surface while
executing another."
  (and (not nested)
       (eq (mode-for registry scope) :ptc)
       (not (equal name +run-code-name+))))

(defun resolve-execution (registry name scope nested &optional tool-set)
  "The definition that MAY EXECUTE for NAME, or NIL when the call must be rejected.

The registry view is presentation-agnostic; here a model-direct call under `ptc'
may only name the reserved transport, while a nested sub-dispatch may call any
visible tool.  Denial surfaces as UNKNOWN_TOOL through the executor, which is what
an absent definition does."
  (let ((tool (tool-runtime-executable registry name scope tool-set)))
    (when (and tool (not (%collapses-p registry name scope nested)))
      tool)))

;;; ---------------------------------------------------------------------------
;;; Projections
;;; ---------------------------------------------------------------------------

(defun schema-of (definition detach)
  "DEFINITION projected onto the one tool schema its consumers share.

The shape is `(:NAME TEXT :DESCRIPTION TEXT :PARAMETERS SCHEMA)', which is what
EIKONAL.HARNESS.CORE.SYSTEM-PROMPT's tool providers answer and what a request header carries
in its `:TOOLS' — one shape, as upstream has one interface.

DETACH decides whether the parameter object is snapshotted, which is what keeps
one assembly's mutations from reaching the next one's."
  (let ((name (%tool-name definition))
        (parameters (%tool-parameters definition)))
    (multiple-value-bind (detached present)
        (if detach (snapshot-json-value parameters) (values parameters t))
      (unless present
        (error 'not-lossless-before-projection-error
               :name name :subject "parameters" :projection "schema"))
      (append (list :name name
                    :description (%tool-description definition)
                    :parameters detached)
              ;; A definition that asks for deferred loading states it, and one
              ;; that does not stays the three-member shape every consumer reads.
              (when (%field definition "defer-loading")
                (list :defer-loading t))))))

(defun tool-runtime-all-definitions (registry)
  "Every tool definition registered anywhere in REGISTRY, deduplicated by name.

The registry's global layer is visited first, then each scope overlays; a name
first seen globally keeps that definition.  This is the inspection view an
exporter needs — ordinary execution still resolves one scope's chain."
  (let ((seen (make-hash-table :test #'equal))
        (definitions '()))
    (flet ((collect (layer)
             (dolist (cell (named-entries-entries (%tool-layer-tools layer)))
               (unless (gethash (car cell) seen)
                 (setf (gethash (car cell) seen) t)
                 (push (cdr cell) definitions)))))
      (let ((layers (%layers registry)))
        (collect (scoped-layers-global layers))
        (maphash (lambda (scope layer)
                   (declare (ignore scope))
                   (collect layer))
                 (scoped-layers-scoped layers))))
    (nreverse definitions)))

(defun tool-runtime-all-schemas (registry)
  "One model-facing schema per tool registered anywhere in REGISTRY.

Answers a vector in registration order; see TOOL-RUNTIME-ALL-DEFINITIONS for the
deduplication rule."
  (map 'vector (lambda (definition) (schema-of definition t))
       (tool-runtime-all-definitions registry)))

(defun tool-runtime-schemas (registry &optional scope tool-set)
  "One deep-cloned model-facing schema per visible tool, in view order.

TOOL-SET, when given, is the step's admission: the schemas are the ones that step
may call, which is what the PTC bindings are built from."
  (map 'vector (lambda (definition) (schema-of definition t))
       (mapcar #'cdr (if tool-set
                         (resolved-tool-set-view tool-set scope)
                         (tool-view-visible (view registry scope))))))

(defun %sdk-schema-of (definition)
  "DEFINITION projected onto the generated SDK contract's wire field names.

The SDK projection is the one consumer that keeps the upstream spelling: its
renderers read `name'/`description'/`parameters'/`output' by those names, because
what they emit is a typed stub of the WIRE schema rather than this port's own
tool-schema record."
  (let ((name (%tool-name definition)))
    (multiple-value-bind (parameters present) (snapshot-json-value (%tool-parameters definition))
      (unless present
        (error 'not-lossless-before-projection-error
               :name name :subject "parameters" :projection "SDK"))
      (multiple-value-bind (output output-present)
          (snapshot-json-value (%output-schema (%tool-output definition)))
        (unless output-present
          (error 'not-lossless-before-projection-error
                   :name name :subject "output schema" :projection "SDK"))
        (list "name" name
              "description" (%tool-description definition)
              "parameters" parameters
              "output" output)))))

(defun sdk-schemas (registry &optional scope tool-set)
  "Visible callable tools projected onto the generated PTC mode SDK contract.

Answers a LIST, which is what the two SDK renderers take: their own cases pass one,
and the section body is text, so the registry does the coercion rather than each
renderer.

TOOL-SET, when given, is the step's admission: a tool its condition excluded is not
a binding the generated program may call.

The reserved transport is excluded: it is the entry point, not a binding, and the
SDK section is what a program calls the rest through."
  (map 'list #'%sdk-schema-of
       (remove-if (lambda (definition) (equal +run-code-name+ (%tool-name definition)))
                  (mapcar #'cdr (if tool-set
                                    (resolved-tool-set-view tool-set scope)
                                    (tool-view-visible (view registry scope)))))))

(defun wire-schemas (registry &optional scope tool-set)
  "One scope's wire schemas and names, for prompt assembly and order validation.

TOOL-SET, when given, is the step's admission: a condition that excluded a tool
removes it from the declarations the model sees.  KNOWN-NAMES stays the whole
visible surface, because it answers order validation rather than availability — a
model naming an unadmitted tool must still be answered as an unknown tool, not as
a malformed prompt.

Restrictions do not make known tools invalid, but a mode collapse does: under
`ptc' the only name the model may call is the transport, while `both' offers every
known name plus it."
  (let* ((resolved (view registry scope))
         (visible (if tool-set
                      (resolved-tool-set-view tool-set scope)
                      (tool-view-visible resolved)))
         (mode (mode-for registry scope))
         (known (tool-view-known-names resolved)))
    (if (eq mode :native)
        ;; Declarations belong to the executor: the registry resolved what may be
        ;; called, the executor says how to present it.  KNOWN-NAMES stays the
        ;; registry's full surface, because order validation is about configuration
        ;; rather than about this step's admission.
        (list :schemas (getf (tool-executor-describe
                              (or (tool-runtime-executor registry)
                                  (error 'tool-executor-unavailable-error))
                              (mapcar #'cdr visible))
                             :schemas)
              :known-names known)
        (progn
          ;; The runtime language is validated BEFORE projecting: SCHEMA-OF reads
          ;; `run_code''s language-aware getters, whose own flavor-table guard
          ;; would otherwise surface first, and the renderer-table rejection is
          ;; the canonical assembly-time error.
          (require-ptc-runtime registry mode)
          (let ((schemas (map 'vector (lambda (definition) (schema-of definition nil))
                              (mapcar #'cdr visible))))
            (if (eq mode :ptc)
                (list :schemas (remove-if-not (lambda (schema) (equal +run-code-name+ (getf schema :name)))
                                              schemas)
                      :known-names (list +run-code-name+))
                (list :schemas schemas
                      :known-names (append known (list +run-code-name+)))))))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun tool-runtime-register (registry ctx definition &optional options)
  "Register DEFINITION through CTX, answering the exact disposer that removes it.

OPTIONS may state `:WHEN', a predicate deciding whether this step's requests may
call the tool.  It receives the activation plist `(:agent :model-selection
:signal)' and is evaluated once per proposed step by TOOL-RUNTIME-RESOLVE; a
registration without one is unconditional.  Availability is a property of the
registration, not of the definition, because two deployments may mount the same
definition under different gates.

CTX decides the layer — the context-global one, or the one for CTX's scope — and
owns the registration: the port's answer for the original's traceable `this.ctx`,
which Cordis rebinds to the caller and which a Common Lisp call passes explicitly
(see EIKONAL.HARNESS.CORE.SYSTEM-PROMPT).  Passing a scoped context is what makes a tool
visible to that scope alone; a scoped tool shadows a global of the same name.

A duplicate within one layer and the reserved `run_code' name are refused here
rather than at dispatch."
  (let* ((name (%tool-name definition))
         (output (%tool-output definition)))
    (unless (and (json-object-p output)
                 (functionp (%field output "render"))
                 (let ((projector (%field output "presentation-meta")))
                   (or (null projector) (functionp projector))))
      (error 'tool-output-declaration-error :name name))
    (assert-supported-json-schema (%output-schema output))
    (let ((timeout (%field definition "timeout-ms")))
      (when (and (%stated-p definition "timeout-ms")
                 (or (not (%json-number-p timeout)) (not (plusp timeout))))
        (error 'tool-timeout-not-finite-error :name name)))
    ;; Reserved unconditionally: any agent may select a code mode for itself, so
    ;; a name free to take under the deployment default would become a collision
    ;; the moment a preset mounted.
    (when (equal name +run-code-name+)
      (error 'reserved-tool-name-error :name +run-code-name+))
    (let ((when (getf options :when)))
      (unless (or (null when) (functionp when))
        (error 'tool-when-not-callable-error :name name))
      (scoped-layers-effect (%layers registry) ctx
                            (lambda (layer)
                              (let ((undo (named-entries-insert
                                           (%tool-layer-tools layer) name definition)))
                                (when when
                                  (setf (gethash name (%tool-layer-conditions layer)) when))
                                (lambda ()
                                  (when when
                                    (remhash name (%tool-layer-conditions layer)))
                                  (funcall undo))))
                            :label "tools.register()"))))

(defun tool-runtime-restrict (registry ctx filter)
  "Restrict global tools for CTX's scope, answering the exact lifting disposer.

FILTER is a plist of `:ALLOW' (keep only these) and/or `:DENY' (remove these),
each a sequence of global tool names.  Empty filters, unknown names, scope-local
names, and the reserved transport name are refused; restrictions intersect and
scoped registrations stay visible.  The values are compiled here, so a caller that
mutates its own sequence afterwards cannot change the filter."
  (unless (scope-of ctx)
    (error 'restrict-unscoped-error))
  (when (and (not (%stated-p filter :allow)) (not (%stated-p filter :deny)))
    (error 'restrict-empty-filter-error))
  (let ((allow (and (%stated-p filter :allow) (copy-list (coerce (getf filter :allow) 'list))))
          (deny (and (%stated-p filter :deny) (copy-list (coerce (getf filter :deny) 'list)))))
    (when (member +run-code-name+ (append allow deny) :test #'equal)
      (error 'restrict-reserved-name-error :name +run-code-name+))
    (let ((known (tool-view-restrictable-names (view registry (scope-of ctx)))))
      (let ((unknown (remove-if (lambda (name) (gethash name known))
                                (append allow deny))))
        (when unknown
          (error 'restrict-unknown-global-tools-error
                 :unknown unknown
                 :known (let ((names (sort (loop for name being the hash-keys of known collect name) #'string<)))
                          (if names (format nil "~{~a~^, ~}" names) "(none)"))))))
    (scoped-layers-effect
     (%layers registry) ctx
     (lambda (layer)
       (anonymous-entries-append
        (%tool-layer-restrictions layer)
        (append (when (%stated-p filter :allow) (list :allow allow))
                (when (%stated-p filter :deny) (list :deny deny)))))
     :label "tools.restrict()")))

(defun tool-runtime-guard (registry ctx guard)
  "Register a monotonic guard after the extensible `tools/pre-execute' waterfall.

CTX decides the layer: a context-global one applies to every call, while a guard
registered through a scoped context applies only to that scope.  Any matching
guard may deny by returning a reason, while no guard can force-allow a call
another guard denied.  Answers the exact effect disposer, so an owner can nest it
in an ordered composite effect."
  (scoped-layers-effect (%layers registry) ctx
                        (lambda (layer)
                          (anonymous-entries-append (%tool-layer-guards layer) guard))
                        :label "tools.guard()"
                        :notify nil))

(defun guard-reason (registry exec)
  "The first monotonic denial from the global layer then EXEC's chain, farthest first."
  (let ((global (%layer-guard-reason (scoped-layers-global (%layers registry)) exec)))
    (when global (return-from guard-reason global)))
  (let ((agent (execution-agent (execution-from-plist exec))))
    (when agent
      (dolist (layer (scoped-layers-chain-layers (%layers registry) agent))
        (let ((reason (%layer-guard-reason layer exec)))
          (when reason (return reason)))))))

;;; ---------------------------------------------------------------------------
;;; Classification
;;; ---------------------------------------------------------------------------

(defun tool-runtime-execution-mode (registry input)
  "Classify a pending call through the caller's visible tool definition.

Only an exact T is parallel; an unknown, hidden, undeclared, invalid, or throwing
classifier is exclusive.  Fail-closed is the whole point: a tool that cannot say
whether it tolerates overlap must not be overlapped."
  (let ((tool (resolve-execution registry (getf input :name) (getf input :agent)
                                 (not (null (getf input :parent)))
                                 (getf input :tool-set))))
    (if (null tool)
        (list :kind :exclusive)
        (let ((classifier (%tool-is-concurrency-safe tool)))
          (if (null classifier)
              (list :kind :exclusive)
              (handler-case
                  (if (eq t (funcall classifier (getf input :arguments)))
                      (list :kind :parallel)
                      (list :kind :exclusive))
                (error () (list :kind :exclusive))))))))

;;; ---------------------------------------------------------------------------
;;; The sub-dispatch log waterfall
;;; ---------------------------------------------------------------------------

(defun shape-dispatch-log (registry dispatch)
  "Run the `tools/ptc-dispatch-log' waterfall over one settled sub-dispatch.

Answers the content the bridge should log on `tool/ptc-dispatch'.  Contained: when
a listener throws, the original settled content is logged, because that failure
must not fail the dispatch or omit the settle event.  Private to the bridge this
registry constructs, which receives it as a capability parameter — the waterfall,
not this invoker, is the public extension point."
  (handler-case
      (cordis:context-waterfall
       (scope-target (cordis:service-ctx registry) registry (getf dispatch :agent))
       'tools/ptc-dispatch-log dispatch
       (lambda (dispatch next)
         (declare (ignore next))
         (getf dispatch :content)))
    (error (condition)
      (cordis:logger-warn
       (cordis:context-logger (cordis:service-ctx registry))
       "tools: ptc-dispatch-log listener failed for ~a: ~a; logging the original settled content"
       (getf dispatch :name) (%error-message condition))
      (getf dispatch :content))))

;;; ---------------------------------------------------------------------------
;;; The execution pipeline
;;; ---------------------------------------------------------------------------
;;; One call crosses snapshot, ordered pre-policy, monotonic guards, an
;;; around-dispatch waterfall, the body, ordered post-policy, a tool-owned content
;;; transform, and final materialization.  The registry mints the execution object
;;; once and keeps its identity in weak tables, so the pipeline's views are
;;; readonly by convention: every phase reads the same plist the caller's input
;;; produced.

(defstruct (cancellation-state (:constructor %make-cancellation-state
                                 (&key caller-signal)))
  "One execution's caller cancellation and whether its body has started."
  (caller-signal nil :read-only t)
  (body-invoked-p nil))

(defun %cancellation-state (registry exec)
  "EXEC's caller cancellation and dispatch state, or the invariant failure."
  (or (gethash exec (%cancellation-states registry))
      (error 'missing-cancellation-state-error)))

(defun %deferred-contexts-of (registry exec)
  "The growable list of contexts EXEC's body deferred, or the invariant failure."
  (or (gethash exec (%deferred-contexts registry))
      (error 'unprepared-execution-error)))

(defun caller-cancelled-p (registry exec)
  "Whether EXEC's ORIGINAL caller signal is currently aborted."
  (abort-signal-aborted-p
   (cancellation-state-caller-signal (%cancellation-state registry exec))))

(defun mark-canonical (registry exec result)
  "Mark RESULT as registry-normalized for EXEC's token only."
  (setf (gethash result (%canonical-results registry))
        (execution-token (execution-from-plist exec)))
  result)

(defun materialize-final-result (result)
  "Materialize the authoritative commit outcome once, immediately before notification.

The presentation fields are snapshotted and the successful value rides outside
that snapshot, as upstream's spread does: a failure carries no value at all, and a
success carries the one the body produced rather than a copy of it."
  (let* ((result (tool-result-from-plist result))
         (presentation (append (list :content (tool-result-content result))
                               (when (tool-result-meta-present-p result)
                                 (list :meta (tool-result-meta result)))
                               (when (tool-result-additional-contexts-present-p result)
                                 (list :additional-contexts
                                       (tool-result-additional-contexts result))))))
    (if (tool-result-is-error-p result)
        (%materialize-presentation (list* :is-error t
                                         :error (tool-result-error result)
                                          presentation))
        (let ((detached (%materialize-presentation
                         (append (list :is-error nil) presentation
                                 (when (eq t (tool-result-concludes-turn-p result))
                                   (list :concludes-turn t))))))
          (deep-freeze (%with-field detached :value (tool-result-value result)))))))

(defun create-success-result (registry exec tool candidate)
  "Snapshot, validate, render, and optionally project one successful body value."
  (let ((name (%tool-name tool))
        (output (%tool-output tool)))
    (let ((detached (%snapshot-tool-value name candidate)))
      (let ((violations (validate-json-schema-value (%output-schema output) detached "value")))
        (when violations
          (error (make-tool-output-error name violations))))
      (let* ((value (deep-freeze detached))
             (content (nth-value 0 (%project name "render" (%output-render output)
                                            (execution-arguments (execution-from-plist exec)) value)))
             (projector (%field output "presentation-meta"))
             ;; Presentation metadata is computed only for a TOP-LEVEL call: a
             ;; nested composite dispatch ferries its value, not its card.
             (meta-present (and (null (execution-parent (execution-from-plist exec))) (not (null projector))))
             (meta (when meta-present
                     (nth-value 0 (%project name "presentationMeta" projector
                                            (execution-arguments (execution-from-plist exec)) value))))
             (concludes (gethash exec (%concluding-executions registry))))
        (mark-canonical
         registry exec
         (materialize-final-result
          (append (list :is-error nil :value value :content content)
                  (when meta-present (list :meta meta))
                  (when concludes (list :concludes-turn t)))))))))

(defun normalize-dispatch-result (registry exec result)
  "Normalize an around-dispatch wrapper's authored result through the output contract."
  (let* ((execution (execution-from-plist exec))
         (token (execution-token execution)))
    (if (eq (gethash result (%canonical-results registry)) token)
        result
      (let ((result (tool-result-from-plist result)))
        (if (tool-result-is-error-p result)
            (mark-canonical registry exec
                            (append (list :is-error t
                                          :error (tool-result-error result)
                                          :content (tool-result-content result))
                                    (when (tool-result-meta-present-p result)
                                      (list :meta (tool-result-meta result)))
                                    (when (tool-result-additional-contexts-present-p result)
                                      (list :additional-contexts
                                            (tool-result-additional-contexts result)))))
            (let ((tool (resolve-execution registry (execution-name execution)
                                           (execution-agent execution)
                                           (not (null (execution-parent execution)))
                                           (execution-tool-set execution))))
              (unless tool
                (error (make-tool-not-found-error (execution-name execution))))
              (let ((normalized (create-success-result registry exec tool
                                                       (tool-result-value result))))
                (mark-canonical registry exec
                                (if (tool-result-additional-contexts-present-p result)
                                    (%with-field normalized :additional-contexts
                                                 (%contexts
                                                  (tool-result-additional-contexts result)))
                                    normalized)))))))))

(defun cancellation-result (registry exec prior)
  "The canonical cancellation outcome, selected by whether the body started."
  (if (cancellation-state-body-invoked-p (%cancellation-state registry exec))
      (tool-aborted-result prior)
      (tool-aborted-before-dispatch-result prior)))

(defun service-ask (registry exec ask)
  "Resolve an `ask' decision to allow or deny through the approval seam.

The seam is consumed opportunistically: a deployment that composes no approval
service keeps the historical degrade to deny, and an unmount mid-session degrades
the same way on the next ask.  An agent-less execution also degrades — without an
agent there is no session to audit to and no UI to route to.  Otherwise the
outcome maps one-to-one: `:ALLOWED-ONCE' proceeds, and the three non-grants deny
with distinct reasons so the model can tell a human \"no\" from an absent
approval channel."
  (let* ((execution (execution-from-plist exec))
         (approval (%peek-service (cordis:service-ctx registry) +approval-service-name+))
         (name (execution-name execution)))
    (cond
      ((null approval)
       (list :decision (list :kind :deny
                             :reason (or (getf ask :reason)
                                         (format nil "tool ~s requires approval (not yet supported)" name)))
             :approval-cancelled nil))
      ((null (execution-agent execution))
       (list :decision (list :kind :deny
                             :reason (format nil "tool ~s requires approval, but the call has no agent to route it through" name))
             :approval-cancelled nil))
      (t
       (let ((request (append (list :agent (execution-agent execution)
                                    :tool-name name
                                    :call-id (execution-call-id execution))
                              (when (getf ask :reason) (list :reason (getf ask :reason)))
                              (list :signal (execution-signal execution))))
             (last-outcome nil))
         (labels ((ask (attempt)
                    (restart-case
                        (let ((outcome (approval-service-request approval request)))
                          (setf last-outcome outcome)
                          (when (member outcome '(:rejected :cancelled :unavailable))
                            (signal 'tool-approval-refused
                                    :outcome outcome
                                    :tool-name name
                                    :call-id (execution-call-id execution)
                                    :attempt attempt))
                          outcome)
                      (retry-approval ()
                        :report "Ask the approval channel again"
                        (if (>= attempt *max-approval-retries*)
                            (or last-outcome :unavailable)
                            (ask (1+ attempt))))
                      (deny-approval ()
                        :report "Deny this tool call without asking again"
                        :rejected))))
           (let ((outcome (ask 0)))
             (case outcome
               (:allowed-once (list :decision (list :kind :allow) :approval-cancelled nil))
               (:rejected (list :decision (list :kind :deny
                                                :reason (format nil "the user rejected tool ~s" name))
                                :approval-cancelled nil))
               (:cancelled (list :decision (list :kind :deny
                                                 :reason (format nil "approval for tool ~s was cancelled" name))
                                 :approval-cancelled t))
               (:unavailable (list :decision (list :kind :deny
                                                   :reason (format nil "tool ~s requires approval, but no approval channel is available" name))
                                   :approval-cancelled nil))
               (t (assert-never outcome "ApprovalOutcome"))))))))))

(defun create-execution (registry input)
  "Materialize INPUT into a fresh execution, or the final result that ends it early.

Two shortcuts bypass the policy pipeline.  A MISSING TOOL keeps the historical
dispatch-stage UNKNOWN_TOOL path, so policy listeners still see every name that
reaches the registry.  A MODE-COLLAPSED call is deterministically denied, so it
terminates here: pre-execute listeners, approval `ask', and guards must never
observe — let alone approve — a call that can only fail.  Its pre-dispatch abort
still wins, because a collapse must not turn an already-cancelled call into a
different failure."
  (let* ((token (make-symbol "eikonal.harness.tool.execution"))
         (call-id (getf input :call-id))
         (name (getf input :name))
         (agent (getf input :agent))
         (parent (getf input :parent))
         (signal (getf input :signal))
         (visible (tool-runtime-executable registry name agent (getf input :tool-set)))
         (collapsed (and visible (%collapses-p registry name agent (not (null parent)))))
         (deferred (make-array 4 :adjustable t :fill-pointer 0))
         ;; Every key is built here, so the two thunks below can be installed
         ;; in place: SETF GETF rewrites the existing pair rather than
         ;; prepending a second one.
         (base (append (list :token token
                             :call-id call-id
                             :root-call-id (or (getf input :root-call-id) call-id)
                             :name name
                             ;; Snapshot the tool's own recovery declaration;
                             ;; a later re-registration must not change what
                             ;; this already-dispatched call retries.
                             :retryable (and visible (%field visible "retryable"))
                             :signal signal)
                       (when agent (list :agent agent))
                       (when parent (list :parent parent))
                       ;; The step's admission follows the call through every
                       ;; later stage: dispatch re-checks it, and a name the step
                       ;; never admitted must read as unknown rather than run.
                       (when (getf input :tool-set)
                         (list :tool-set (getf input :tool-set)))
                       (when (%stated-p input :schema) (list :schema (getf input :schema)))
                       (list :arguments nil
                             :defer-context nil
                             :conclude-turn nil)))
         ;; The finalizer is captured BEFORE argument materialization: the
         ;; contract snapshots the callback when the call starts, because an
         ;; arguments getter can replace or clear the registered callback while
         ;; the value is snapshotted.  The collapse only decides whether the
         ;; CAPTURED callback is retained — the pre-dispatch abort keeps it, while
         ;; a live collapsed call (denied, or invalid-args) drops it.
         (captured (and visible (%tool-finalize-content visible)))
         (captured-projector (and visible (%tool-project-content visible))))
    (flet ((finalizer-for ()
             (if (and collapsed (not (abort-signal-aborted-p signal))) nil captured))
           (projector-for ()
             (if (and collapsed (not (abort-signal-aborted-p signal))) nil captured-projector)))
      (handler-case
          (multiple-value-bind (detached present) (snapshot-json-value (getf input :arguments))
            (unless present
              (error 'execution-arguments-not-lossless-error))
            (let ((exec (%with-field base :arguments (deep-freeze detached))))
              (setf (gethash exec (%deferred-contexts registry)) deferred)
              (setf (gethash exec (%content-finalizers registry)) (finalizer-for)
                    (gethash exec (%content-projectors registry)) (projector-for))
              (let ((state (%make-cancellation-state :caller-signal signal)))
                (setf (gethash exec (%cancellation-states registry)) state))
              (setf (getf exec :defer-context)
                    (lambda (context) (vector-push-extend context deferred) nil))
              (setf (getf exec :conclude-turn)
                    (lambda ()
                      (setf (gethash exec (%concluding-executions registry)) t)
                      nil))
              (cond
                (collapsed
                 (if (abort-signal-aborted-p signal)
                     (make-tool-stage :final-result :exec exec
                                      :result (tool-aborted-before-dispatch-result))
                     ;; The name IS visible, so the denial carries the route the
                     ;; model must take instead.  Without it the model reads a
                     ;; bare `unknown tool' for a tool the prompt just declared
                     ;; and concludes the deployment is broken.
                     (make-tool-stage :final-result :exec exec
                                      :result (%error-result
                                               (make-tool-not-found-error
                                                name
                                                (format nil "only `~a` is callable directly — call `~a` from inside a `~a` program instead"
                                                        +run-code-name+ name +run-code-name+))))))
                (t (make-tool-stage :ready :exec exec)))))
        (error (condition)
          (let ((exec (%with-field base :arguments nil)))
            (setf (gethash exec (%content-finalizers registry)) (finalizer-for)
                  (gethash exec (%content-projectors registry)) (projector-for))
            (make-tool-stage :final-result :exec exec
                             :result (%error-result condition))))))))

(defun prepare-execution (registry input next)
  "Snapshot INPUT and run the ordered pre-execute and guard stages.

NEXT receives the scheduler step the caller should take, which is the original's
continuation: `execute' completes the pipeline from it, while the staged
scheduler's PREPARE answers it unchanged."
  (let ((created (create-execution registry input)))
    (unless (eq (tool-stage-kind created) :ready)
      (return-from prepare-execution (funcall next created)))
    (let ((exec (tool-stage-exec created)))
      (when (caller-cancelled-p registry exec)
        (return-from prepare-execution
          (funcall next (make-tool-stage :final-result :exec exec
                                         :result (tool-aborted-before-dispatch-result)))))
      (handler-case
          (let* ((carrier (scope-target (cordis:service-ctx registry) registry (execution-agent (execution-from-plist exec))))
                 (gate (cordis:context-waterfall
                        carrier 'tools/pre-execute exec
                        (lambda (exec next)
                          (declare (ignore exec next))
                          (list :kind :allow))))
                 (resolution (if (eq (getf gate :kind) :ask)
                                 (service-ask registry exec gate)
                                 (list :decision gate :approval-cancelled nil)))
                 (decision (getf resolution :decision)))
            (cond
              ;; An abort that overtook the approval question wins over it; an
              ;; abort observed after a decision that did not come from the
              ;; approval channel is the ordinary check below.
              ((and (caller-cancelled-p registry exec) (getf resolution :approval-cancelled))
               (funcall next (make-tool-stage :post-result :exec exec
                                              :result (tool-aborted-before-dispatch-result))))
              ((eq (getf decision :kind) :cancel)
               (funcall next (make-tool-stage :post-result :exec exec
                                              :result (tool-aborted-before-dispatch-result))))
              (t
               (let ((reason (if (eq (getf decision :kind) :allow)
                                 (guard-reason registry exec)
                                 (getf decision :reason)))
                     (info (if (eq (getf decision :kind) :deny)
                               (getf decision :info)
                               nil)))
                 (cond
                   (reason
                    (funcall next
                             (make-tool-stage :post-result :exec exec
                                              :result (materialize-final-result
                                                       (list :content (vector (list :type :text
                                                                                    :text (format nil "Error: ~a" reason)))
                                                             :is-error t
                                                             :error (list* :message reason
                                                                           (when info (list :info info))))))))
                   ((caller-cancelled-p registry exec)
                    (funcall next (make-tool-stage :post-result :exec exec
                                                   :result (tool-aborted-before-dispatch-result))))
                   (t (funcall next (make-tool-stage :dispatch :exec exec))))))))
        (error (condition)
          (funcall next (make-tool-stage :final-result :exec exec
                                         :result (%error-result condition))))))))

(defun dispatch-tool-body (registry exec)
  "Dispatch the registered body with the original caller signal fused back in.

Cancellation never abandons the body: a started call runs to completion inside
this function before its outcome becomes ABORTED, and the fusion means an
around-wrapper's replacement signal cannot detach caller cancellation.

A body failure first signals TOOL-CALL-FAILED from inside three restarts —
RETRY-TOOL-CALL, CONTINUE-TOOL-CALL, and ABORT-TOOL-CALL.  With no handler the
signal returns and the canonical error result is produced exactly as before; a
handler that invokes a restart transfers control instead (see RECOVERY.LISP)."
  (let* ((state (%cancellation-state registry exec))
         (wrapper-signal (execution-signal (execution-from-plist exec)))
         (fused (%fuse-tool-signals (cancellation-state-caller-signal state)
                                    wrapper-signal))
         (signal (fused-signal-signal fused)))
    (when (abort-signal-aborted-p signal)
      (funcall (fused-signal-dispose fused))
      (return-from dispatch-tool-body (tool-aborted-before-dispatch-result)))
    (setf (getf exec :signal) signal)
    (labels ((resolve-tool ()
               (or (resolve-execution registry (execution-name (execution-from-plist exec)) (execution-agent (execution-from-plist exec))
                                      (not (null (execution-parent (execution-from-plist exec))))
                                      (execution-tool-set (execution-from-plist exec)))
                   (error (make-tool-not-found-error (execution-name (execution-from-plist exec))))))
             (succeed (tool value)
               (handler-case
                   (let ((result (create-success-result registry exec tool value)))
                     (if (abort-signal-aborted-p signal)
                         (tool-aborted-result result)
                         result))
                 (error (condition) (%error-result condition))))
             (attempt (number)
               (restart-case
                   (handler-case
                       (let* ((tool (resolve-tool))
                              (returned nil)
                              (failure nil))
                         (handler-case
                             (progn
                               (setf (cancellation-state-body-invoked-p state) t)
                               (setf returned
                                     (funcall (%tool-execute tool)
                                              (execution-arguments (execution-from-plist exec)) exec)))
                           (error (cause)
                             ;; The registry's policy is a real handler on the
                             ;; signalled condition: it sees the original cause
                             ;; and can invoke any recovery restart.  A policy
                             ;; failure must not replace the body's own failure,
                             ;; so it is contained; a restart it invokes unwinds
                             ;; past this clause.
                             (handler-bind
                                 ((tool-call-failed
                                    (lambda (condition)
                                      (unless (abort-signal-aborted-p signal)
                                        (let ((policy (tool-runtime-recovery-policy
                                                       registry)))
                                          (when policy
                                            (handler-case
                                                (funcall policy
                                                         (tool-call-failed-cause
                                                          condition)
                                                         (tool-call-failed-exec
                                                          condition))
                                              (error () nil))))))))
                               (signal 'tool-call-failed
                                       :cause cause :exec exec :attempt number))
                             (setf failure cause)))
                         (if failure
                             (%error-result failure)
                             (succeed tool returned)))
                     (error (condition) (%error-result condition)))
                 (retry-tool-call (&optional reason)
                   :report "Retry this tool call"
                   (declare (ignore reason))
                   (if (>= number (%max-retry-attempts registry))
                       (%error-result
                        (make-condition 'tool-retry-exhausted-error
                                        :tool-name (execution-name (execution-from-plist exec))
                                        :attempts (1+ number)
                                        :message (format nil
                                                         "tool ~s still failed after ~d attempts"
                                                         (execution-name (execution-from-plist exec))
                                                         (1+ number))))
                       (progn
                         ;; A failed attempt may already have deferred contexts;
                         ;; keeping them would duplicate the note once the retry
                         ;; succeeds.
                         (let ((deferred (%deferred-contexts-of registry exec)))
                           (setf (fill-pointer deferred) 0))
                         (attempt (1+ number)))))
                 (continue-tool-call (value)
                   :report "Use a supplied value as this tool call's result"
                   (handler-case
                       (succeed (resolve-tool) value)
                     (error (condition) (%error-result condition))))
                 (abort-tool-call (&optional (message "tool call aborted by a recovery handler")
                                             (code "TOOL_RECOVERY_ABORTED"))
                   :report "Abort this tool call with a recovery error"
                   (%error-result
                    (make-condition 'tool-recovery-aborted-error
                                    :message message :code code))))))
      (unwind-protect
           (attempt 0)
        (funcall (fused-signal-dispose fused))
        (setf (getf exec :signal) wrapper-signal)))))

(defun dispatch-scheduled-execution (registry exec)
  "Run around-dispatch and the body, then carry deferred context onto the result.

Tool and unknown-tool failures still receive post-execute; only a pipeline failure
is already final."
  (handler-case
      (let* ((carrier (scope-target (cordis:service-ctx registry) registry (execution-agent (execution-from-plist exec))))
             (result (cordis:context-waterfall
                      carrier 'tools/execute exec
                      (lambda (inner next)
                        (declare (ignore next))
                        (dispatch-tool-body registry inner))))
             (normalized (normalize-dispatch-result registry exec result))
             (deferred (coerce (%deferred-contexts-of registry exec) 'list)))
        (let ((carried (if (null deferred)
                           normalized
                           (mark-canonical registry exec
                                           (%with-field normalized :additional-contexts
                                                        (%merge-contexts deferred (getf normalized :additional-contexts)))))))
          (make-tool-stage :post-result
                           :result (if (and (caller-cancelled-p registry exec)
                                            (not (getf carried :is-error)))
                                       (cancellation-result registry exec carried)
                                       carried))))
    (error (condition)
      (make-tool-stage :final-result :result (%error-result condition)))))

(defun post-execute (registry exec result)
  "Run the `tools/post-execute' waterfall and apply its decision.

`accept' keeps the call successful, replacing the content when one is given;
`block' turns it into an `isError' whose content is the corrective feedback.
Either may attach additional contexts, which ride on the returned result for the
loop's active-batch FIFO.  Context deferred by the body survives an accepted
result but is discarded when the outer call is blocked: a block exposes only what
the blocking decision supplied."
  (let* ((result (tool-result-from-plist result))
         (result-wire (tool-result-to-plist result))
         (carrier (scope-target (cordis:service-ctx registry) registry (execution-agent (execution-from-plist exec))))
         (decision (cordis:context-waterfall
                    carrier 'tools/post-execute exec result-wire
                    (lambda (exec result next)
                      (declare (ignore exec result next))
                      (list :kind :accept))))
         (decision-contexts (getf decision :additional-contexts)))
    (if (eq (getf decision :kind) :block)
        (let ((feedback (getf decision :feedback))
              (message (%failure-message-from-content (getf decision :feedback))))
          (mark-canonical registry exec
                          (list* :content feedback
                                 :is-error t
                                 :error (list :message message)
                                 (let ((contexts (%contexts decision-contexts)))
                                   (when (plusp (length contexts))
                                     (list :additional-contexts contexts))))))
        (progn
          (when (and (%stated-p decision :content) (%stated-p decision :value))
            (error 'post-execute-replaces-both-error))
          (let ((additional (%merge-contexts (tool-result-additional-contexts result)
                                             decision-contexts)))
            (cond
              ((%stated-p decision :value)
               (when (tool-result-is-error-p result)
                 (error 'post-execute-replaces-failed-value-error))
               (let ((tool (resolve-execution registry (execution-name (execution-from-plist exec)) (execution-agent (execution-from-plist exec))
                                               (not (null (execution-parent (execution-from-plist exec))))
                                               (execution-tool-set (execution-from-plist exec)))))
                 (unless tool
                   (error (make-tool-not-found-error (execution-name (execution-from-plist exec)))))
                 (let ((replaced (create-success-result registry exec tool (getf decision :value))))
                   (mark-canonical registry exec
                                   (if (plusp (length additional))
                                       (%with-field replaced :additional-contexts additional)
                                       replaced)))))
              (t
               (let ((next (if (getf decision :content)
                               (%with-field result-wire :content (getf decision :content))
                               result-wire)))
                 (mark-canonical registry exec
                                 (if (plusp (length additional))
                                     (%with-field next :additional-contexts additional)
                                     next))))))))))

(defun apply-projected-content (registry exec result)
  "Apply the snapshotted execution-prepared content transform before post-execute.

A NIL answer preserves the content, and a throwing projector is contained: the
contract requires it to be total, so a failure must not fail the call."
  (let ((projector (gethash exec (%content-projectors registry))))
    (if (null projector)
        result
        (handler-case
            (let ((content (funcall projector exec result)))
              (if (null content) result (%with-field result :content content)))
          (error () result)))))

(defun apply-final-content (registry exec result)
  "Apply the snapshotted tool-owned content transform without exposing other fields.

A NIL answer preserves the content, which is the original's `undefined'."
  (let ((finalizer (gethash exec (%content-finalizers registry))))
    (if (null finalizer)
        result
        (let ((content (funcall finalizer exec result)))
          (if (null content) result (%with-field result :content content))))))

(defun notify-result (registry exec result)
  "Notify observers without exposing a mutation or error channel into the outcome.

Dispatched in parallel rather than by emit because the port's emit does not
contain a throwing listener, and an observer failure must never fail the call; see
the file header for the `internal/dispatch' mode this costs."
  (deep-freeze exec)
  (let* ((execution (execution-from-plist exec))
         (ctx (cordis:service-ctx registry)))
    (handler-case
        (progn
          (cordis:context-parallel (scope-target ctx registry (execution-agent execution))
                                   'tools/result exec result)
          ;; The wire result is what observers already receive; the outcome is
          ;; the same result read as status/code/recoveries, so a surface can
          ;; route without parsing a message.
          (cordis:context-parallel (scope-target ctx registry (execution-agent execution))
                                   'tools/outcome exec (tool-outcome result)))
      (error (condition)
        (dolist (inner (if (typep condition 'cordis:aggregate-error)
                           (cordis:aggregate-error-errors condition)
                           (list condition)))
          (cordis:logger-warn
           (cordis:context-logger ctx)
           "tool ~s (~a): tools/result observer failed: ~a"
           (execution-name execution) (execution-call-id execution)
           (%error-message inner)))))))

(defun finalize-scheduled-execution (registry exec result)
  "Run ordered post-execute, then finalize, materialize, and notify."
  (handler-case
      (let* ((projected (apply-projected-content registry exec result))
             (post-result (post-execute registry exec projected)))
        (finish-scheduled-execution
         registry exec
         (if (and (caller-cancelled-p registry exec) (not (getf post-result :is-error)))
             (cancellation-result registry exec post-result)
             post-result)))
    (error (condition)
      (finish-scheduled-execution registry exec (%error-result condition)))))

(defun finish-scheduled-execution (registry exec result)
  "Materialize the candidate, apply the content transform, materialize, and notify.

Two materializations, as upstream has: a failure discovered in either step is
itself materialized, so what observers receive is always the frozen commit
outcome."
  (let* ((materialized (handler-case (materialize-final-result result)
                         (error (condition) (materialize-final-result (%error-result condition)))))
         (final (handler-case
                    (materialize-final-result (apply-final-content registry exec materialized))
                  (error (condition) (materialize-final-result (%error-result condition))))))
    ;; Observers still receive the frozen wire plist; the caller gets the typed
    ;; view, which the scheduler's consumers already speak.
    (notify-result registry exec final)
    (tool-result-from-plist final)))

(defun complete-scheduled-execution (registry prepared)
  "Complete the pipeline from the scheduler step PREPARE answered."
  (case (tool-stage-kind prepared)
    (:dispatch
     (let ((dispatched (dispatch-scheduled-execution registry (tool-stage-exec prepared))))
       (if (eq (tool-stage-kind dispatched) :post-result)
           (finalize-scheduled-execution registry (tool-stage-exec prepared)
                                        (tool-stage-result dispatched))
           (finish-scheduled-execution registry (tool-stage-exec prepared)
                                       (tool-stage-result dispatched)))))
    (:post-result
     (finalize-scheduled-execution registry (tool-stage-exec prepared)
                                  (tool-stage-result prepared)))
    (:final-result
     (finish-scheduled-execution registry (tool-stage-exec prepared)
                                 (tool-stage-result prepared)))
    (t (assert-never (tool-stage-kind prepared) "scheduled tool preparation"))))

;;; ---------------------------------------------------------------------------
;;; The staged scheduler, and the one entry point
;;; ---------------------------------------------------------------------------

(defun prepare-scheduled-execution (registry input)
  "Run the ordered pre-execute and guard stages for the scheduler.

Internal: ordinary callers use TOOL-RUNTIME-EXECUTE, which completes from here."
  (prepare-execution registry input (lambda (prepared) prepared)))

(defstruct (tool-scheduler (:constructor %make-tool-scheduler
                               (&key prepare dispatch finalize finish)))
  "The staged tool scheduler's four stages, as objects rather than a plist.

Each slot is a function; PREPARE and DISPATCH answer stage plists, FINALIZE and
FINISH answer the typed TOOL-RESULT view."
  (prepare nil :read-only t)
  (dispatch nil :read-only t)
  (finalize nil :read-only t)
  (finish nil :read-only t))

(defun tool-runtime-scheduler (registry)
  "The staged scheduler view of REGISTRY, as a plist of four stages.

The original keys this interface with a private unique symbol so it stays off the
generated service API while the agent loop can still reach it; an exported
function is how a Common Lisp caller reaches a staged interface.

  :PREPARE   materialize the input, run the ordered pre-execute/guard gate, and
             answer what stage follows
  :DISPATCH  run only the around-dispatch and body stage
  :FINALIZE  run post-execute and the tool-owned content transform, then
             materialize and notify; answers a TOOL-RESULT
  :FINISH    run the content transform, then materialize and notify, without
             post-execute; answers a TOOL-RESULT

PREPARE and DISPATCH answer their stage plists.  The two terminal stages answer
the typed view, which is what the agent loop and the `run_code' bridge consume;
TOOL-RUNTIME-EXECUTE converts that view back for the public plist boundary."
  (%make-tool-scheduler
   :prepare (lambda (input) (prepare-scheduled-execution registry input))
   :dispatch (lambda (exec) (dispatch-scheduled-execution registry exec))
   :finalize (lambda (exec result) (finalize-scheduled-execution registry exec result))
   :finish (lambda (exec result) (finish-scheduled-execution registry exec result))))

(defun tool-runtime-execute (registry input &key (result-form :plist))
  "Execute one same-process call through every pipeline stage.

INPUT is a plist of `:CALL-ID', `:NAME', `:ARGUMENTS', `:SIGNAL', and optionally
`:ROOT-CALL-ID', `:SCHEMA', `:AGENT', and `:PARENT'.  The registry assigns the
correlation token before policy begins.

RESULT-FORM is `:PLIST' (the default) for the wire result the durable log and
`tools/result' observers expect, or `:TYPED' for the TOOL-RESULT view.  A caller
that wants the accessors opts in; no existing caller changes."
  (let ((result (prepare-execution
                 registry input
                 (lambda (prepared)
                   (complete-scheduled-execution registry prepared)))))
    (ecase result-form
      (:plist (tool-result-to-plist result))
      (:typed result))))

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

(defparameter +typescript-flavor+
  (list :description
        (concatenate 'string
                     "Execute a TypeScript program against the available tools. Takes two required "
                     "arguments: `code`, the BODY of an async function (erasable syntax only; top-level "
                     "`await` and `return` work), and `description`, a short summary of what the program "
                     "does. Call tools as `await tools.name(args)` per the declarations in the system "
                     "prompt. Only what you print or return is program output — curate it. Image-bearing "
                     "subtool results are attached after the run.")
        :code-description "The program: the body of an async TypeScript function.")
  "The TypeScript `run_code' flavor, and the fallback for a schema read with no
runtime mounted.

A real assembly always resolves a runtime first, so the model never sees this
fallback outside its own language.")

(defparameter +python-flavor+
  (list :description
        (concatenate 'string
                     "Execute a Python program against the available tools. Takes two required "
                     "arguments: `code`, the BODY of an async function (top-level `await` and `return` "
                     "work), and `description`, a short summary of what the program does. Call tools as "
                     "`await tools.name(args)` per the declarations in the system prompt. Use "
                     "`print(...)` and/or `return <value>` for program output — curate it. Image-bearing "
                     "subtool results are attached after the run.")
        :code-description "The program: the body of an async Python function.")
  "The Python flavor, matching the Python SDK projection's own usage instructions.")

(defparameter +typescript-repl-flavor+
  (list :description
        (concatenate 'string
                     "Execute a TypeScript program against the available tools. Takes two required "
                     "arguments: `code`, the program to execute, and `description`, a short summary of "
                     "what the program does. Call tools as `await tools.name(args)` per the declarations "
                     "in the system prompt. Curate the program output. Image-bearing subtool results are "
                     "attached after the run.")
        :code-description "The TypeScript program to execute, following this tool's execution instructions.")
  "The TypeScript flavor of a REPL runtime, whose programs print their output.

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

(defparameter +run-code-output-spec+
  (list "type" "object" "additionalProperties" nil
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
  "The transport's canonical output contract, verbatim from the original.

The sandbox mode is a string enum, so the runtime seam's keyword mode is converted
to its wire spelling at the one place the two vocabularies meet (see
%SANDBOX-OUTPUT).")

(defun %sandbox-output (sandbox)
  "One run's file-policy outcome, in the declared output's wire spelling."
  (list* "mode" (%mode-name (getf sandbox :mode))
         "denied" (getf sandbox :denied)
         (when (%stated-p sandbox :enforcement)
           (list "enforcement" (%mode-name (getf sandbox :enforcement))))))

(defun %run-code-output (runtime result)
  "One run's canonical output, or the canonical code-run failure.

A program failure is a field on the run result rather than a signal out of the
runtime, so the conversion to a model-facing failure happens here: the text
carries the failure kind, the program's own message, and whatever the substrate
captured, which is what lets the model self-correct on the next attempt."
  (let ((failure (getf result :error)))
    (if failure
        (let* ((logs (getf result :logs))
               (sandbox (getf result :sandbox))
               (logs-text (if (plusp (length logs))
                              (format nil "~%Captured output:~%~{~a~^~%~}" (coerce logs 'list))
                              ""))
               (sandbox-text (if (null sandbox)
                                 ""
                                 (format nil "~%File sandbox: ~a~a~a."
                                         (%mode-name (getf sandbox :mode))
                                         (if (getf sandbox :enforcement)
                                             (format nil "; enforcement: ~a"
                                                     (%mode-name (getf sandbox :enforcement)))
                                             "")
                                         (if (getf sandbox :denied) "; operation denied" "")))))
          (error (make-code-run-failed-error
                  (format nil "code run failed (~(~a~)): ~a~a~a~a"
                          ;; The kind is the original's lowercase closed vocabulary
                          ;; (`exception', `timeout', `abort', `worker-exit') and the
                          ;; model-visible sentence spells it as it stands.
                          (getf failure :kind)
                          (getf failure :message)
                          logs-text
                          sandbox-text
                          (if (getf sandbox :denied) (escalation-guidance runtime) "")))))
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
      (funcall (execution-defer-context (execution-from-plist exec))
               (encode-message (create-user-message (tool-result-content result)
                                                    (list :kind :ptc-mode)))))
    (dolist (context (coerce (%contexts (tool-result-additional-contexts result)) 'list))
      (funcall (execution-defer-context (execution-from-plist exec)) context))
    (when (tool-result-concludes-turn-p result)
      (funcall (execution-conclude-turn (execution-from-plist exec))))))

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
     (append (list :root-call-id (getf parent :root-call-id)
                   :parent-call-id (getf parent :call-id)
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
  (let ((agent (getf parent :agent)))
    (when agent
      (session-append (agent-session agent) :tool/ptc-dispatch-start
                      (list :root-call-id (getf parent :root-call-id)
                            :parent-call-id (getf parent :call-id)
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
      (let* ((sub-call-id (format nil "~a:ptc:~d" (getf parent :call-id) (car counter)))
             (input (append (list :call-id sub-call-id
                                  :root-call-id (getf parent :root-call-id)
                                  :name name
                                  :schema schema
                                  :arguments (getf normalized :dispatched))
                            (when (getf parent :agent) (list :agent (getf parent :agent)))
                            ;; The program runs under the step's admission, so a
                            ;; sub-dispatch is admitted by the same set.  Without
                            ;; it a conditional tool's binding would be denied as
                            ;; unknown at dispatch after being offered in the SDK.
                            (when (getf parent :tool-set)
                              (list :tool-set (getf parent :tool-set)))
                            (list :parent (getf parent :token)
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

(defun %run-code-cwd (agent signal)
  "The Session's current working directory for a run_code program, or NIL.

The original resolves this through `workingDirectory.ensure' and refuses an
Agent-owned program when the service is absent.  This port uses the committed
directory when the composition mounts the service and otherwise falls back to the
Session header's original directory, so a deployment that has not mounted it keeps
the pre-0.2.1 behavior; the fallback is stated in the file header and disappears
when every composition mounts the service.  The value is captured when the program
starts, so a nested directory change affects later calls, not the running program."
  (when agent
    (let* ((ctx (agent-ctx agent))
           (service (and ctx
                         (cordis:context-get (cordis:context-root ctx)
                                             +working-directory-service-name+))))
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
                                 :agent (execution-agent (execution-from-plist exec))
                                 :call-id (execution-call-id (execution-from-plist exec))
                                 :tool-name +run-code-name+
                                 :signal (execution-signal (execution-from-plist exec)))))))
      (%throw-if-aborted (execution-signal (execution-from-plist exec)))
      (let* ((agent (execution-agent (execution-from-plist exec)))
             (scheduler (tool-runtime-scheduler registry))
             (shape-dispatch-log (getf options :shape-dispatch-log))
             (functions (make-hash-table :test #'equal))
             (counter (cons 0 nil)))
        ;; The program can bind exactly what its prompt promised: the calling
        ;; agent's visible set, minus the transport itself.  A hash table has no
        ;; prototype chain, so a tool named `__proto__' is an ordinary key here,
        ;; which is what the original's null-prototype table buys.
        (dolist (schema (coerce (tool-runtime-schemas registry agent (execution-tool-set (execution-from-plist exec)))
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
                             (let ((cwd (%run-code-cwd agent run-signal)))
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
                   (let ((signal (execution-signal (execution-from-plist exec))))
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
                     (execution-signal (execution-from-plist exec))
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
