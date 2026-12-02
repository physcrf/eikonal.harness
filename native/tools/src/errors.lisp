;;;; errors.lisp --- the refusals the tool layer authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites across
;;;; packages/core/tools/src.  The original throws an undifferentiated `Error' at
;;;; every one of them, so the only thing a caller can match is the wording.
;;;; Each refusal therefore gets a condition class here, the collection CORDIS
;;;; already performed for property access and CORE/SESSION, CORE/AGENT-LOOP,
;;;; CORE/SYSTEM-PROMPT, and LLM/DEEPSEEK for their own modules, and the reports
;;;; reproduce that wording exactly: the text is what a surface renders, what a
;;;; `run_code' program sees as the message of a refused binding, and what every
;;;; test in this module matches with `search'.
;;;;
;;;; This file does not touch the five classes that predate it —
;;;; JSON-SCHEMA-ERROR, TOOL-ARGS-ERROR, TOOL-NOT-FOUND-ERROR, TOOL-OUTPUT-ERROR,
;;;; and CODE-RUN-FAILED-ERROR.  Those are the original's own typed failures: it
;;;; raises them through a named `Error' subclass with a `code', so they already
;;;; answer "what kind of failure is this" and they carry a HARNESS.ERROR root
;;;; that %ERROR-INFO reads onto the durable result.  What is here is the class
;;;; of refusal that had no type at all, and it deliberately keeps a different
;;;; root — see the note on the base condition below.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  TOOLS-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SESSION-ERROR-CODE and
;;;;     LLM-DEEPSEEK-ERROR-CODE already set; no caller parses a report.
;;;;     The base inherits the bare `error' rather than HARNESS.ERROR, because
;;;;     the original's `errorInfo' tests `instanceof HarnessError' and answers
;;;;     undefined for a plain Error: a refusal filed under HARNESS.ERROR would
;;;;     acquire an `:info' member upstream never wrote, and EIKONAL.HARNESS.LLM.LLM's
;;;;     error chain reads that root's `message' slot instead of the report.
;;;;   A report is derived from the condition's own slots
;;;;     Most refusals name a value the caller needs — a tool name, a mode, the
;;;;     runtime's language — so that value is a slot and the report is computed
;;;;     from it, which is SESSION-PERSISTENCE's reading: one place a message can
;;;;     be wrong instead of two.  A refusal whose wording is fixed states the
;;;;     text in the report and takes no slots.
;;;;   A rendered name is stored, not recomputed
;;;;     `%modeName' lives in INDEX, one component after this file, and a report
;;;;     is a lambda compiled here, so the two refusals that interpolate a mode
;;;;     store the name already spelled the way a model-facing text shows it.
;;;;     The known-language lists are stored the same way: the format directive
;;;;     the original uses is reproduced verbatim at the construction site.
;;;;   One class where only a table's name differs
;;;;     `%SDK-RENDERER' and `%RUN-CODE-FLAVOR' are refused by the same sentence
;;;;     with only the noun naming the table changed, so that noun is a slot,
;;;;     which is CORE/SESSION's reading of its two count refusals and
;;;;     LLM-DEEPSEEK's of its eight option names.  The three `before … projection'
;;;;     refusals share one sentence with two named roles — the member being
;;;;     projected and the projection it feeds — and are read the same way.
;;;;
;;;; Two sites are deliberately outside the family.  `%THROW-IF-ABORTED' and the
;;;; `run_code' binding re-signal a value a caller, a listener, or a failed
;;;; sub-call supplied, wrapping a non-condition in `(error "~a" …)'.  This
;;;; module did not author those failures, so filing them here would classify a
;;;; foreign error by where it happened to pass.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition tools-error (error)
  ((code :initarg :code :reader tools-error-code))
  (:documentation
   "Base for every refusal this module authors itself, other than the five
pre-existing typed failures the file header records.

CODE is the stable machine-readable tag — `:MAX-PARALLEL-SUB-CALLS',
`:RESERVED-TOOL-NAME' — and is what a caller routes on.  Every subclass reports
the wording the original threw, so a surface that renders this family renders
what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (tools-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Values that must survive a JSON round trip
;;; ---------------------------------------------------------------------------

(define-condition tool-result-not-lossless-error (tools-error)
  ()
  (:default-initargs :code :tool-result-not-lossless)
  (:documentation
   "A durable tool result is not losslessly JSON-serializable.

The pipeline materializes the final result before notifying anyone about it, so a
presentation a JSON writer would mangle is refused here rather than logged.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool result must be losslessly JSON-serializable" stream))))

(define-condition execution-arguments-not-lossless-error (tools-error)
  ()
  (:default-initargs :code :execution-arguments-not-lossless)
  (:documentation
   "An execution's arguments are not losslessly JSON-serializable.

Distinct from TOOL-ARGUMENTS-NOT-LOSSLESS-ERROR, which refuses a `run_code'
program's binding argument before a sub-dispatch exists; this one refuses the
arguments of the call the pipeline was asked to run at all.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool execution arguments must be losslessly JSON-serializable"
                           stream))))

;;; ---------------------------------------------------------------------------
;;; The registry's configuration
;;; ---------------------------------------------------------------------------

(define-condition removed-tool-config-error (tools-error)
  ((field :initarg :field :reader removed-tool-config-error-field))
  (:default-initargs :code :tool-config)
  (:documentation
   "A tools-row field a later release removed is still stated.

`mode' was removed in 0.2.1-rc.3: the execution form is the executor a composition
mounts.  The schema no longer declares it, and the object parser keeps undeclared
keys rather than refusing them, so the removal is refused here explicitly rather
than silently accepted and ignored.")
  (:report (lambda (condition stream)
             (format stream "the tools config field ~s was removed; mount a tool-executor row instead"
                     (removed-tool-config-error-field condition)))))

(define-condition max-parallel-sub-calls-error (tools-error)
  ()
  (:default-initargs :code :max-parallel-sub-calls)
  (:documentation
   "The overlap cap is not a positive integer.

The original resolves this at the owning config boundary because a direct
construction — a test's `new ToolRuntime(ctx)' — never passes through the
Loader's schema, so the bound has to hold on that path too.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "maxParallelSubCalls must be a positive integer" stream))))

(define-condition sdk-renderer-missing-error (tools-error)
  ((language :initarg :language :reader sdk-renderer-missing-error-language))
  (:default-initargs :code :sdk-renderer-missing)
  (:documentation
   "The loaded runtime's language has no SDK renderer, at the one site that
already holds the runtime.

REQUIRE-PTC-RUNTIME rejects the same absence with
UNSUPPORTED-RUNTIME-LANGUAGE-ERROR, which also lists the known languages; this
one is the section body's own guard, where the language was read from a runtime
in hand and the sentence names no table of alternatives.")
  (:report (lambda (condition stream)
             (format stream "dsh-tools: no SDK renderer for ~a"
                     (sdk-renderer-missing-error-language condition)))))

(define-condition ptc-runtime-missing-error (tools-error)
  ((mode :initarg :mode :reader ptc-runtime-missing-error-mode))
  (:default-initargs :code :ptc-runtime-missing)
  (:documentation
   "A PTC presentation mode was selected and no PTC runtime is mounted.

MODE is the mode's own lowercase name rather than the keyword, which is how the
model-facing text spells it; see the file header for why the name is stored and
not recomputed from the keyword here.")
  (:report (lambda (condition stream)
             (format stream
                     "dsh-tools: mode \"~a\" requires a PTC runtime — load a ctx.ptcRuntime implementation (e.g. @deepseek-ai/dsh-ptc-runtime-node) or set tools mode to \"native\""
                     (ptc-runtime-missing-error-mode condition)))))

(define-condition unsupported-runtime-language-error (tools-error)
  ((table :initarg :table :reader unsupported-runtime-language-error-table)
   (language :initarg :language :reader unsupported-runtime-language-error-language)
   (known :initarg :known :reader unsupported-runtime-language-error-known))
  (:default-initargs :code :unsupported-runtime-language)
  (:documentation
   "A mounted PTC runtime's language has no entry in a per-language table.

One class for both tables because the sentence is one sentence with the table's
own noun in it — the SDK renderers and the `run_code' schema flavors are refused
the same way — and TABLE is which one.  KNOWN is the alternative list already
rendered, because the directive that builds it belongs with the table and the
report is compiled one component before both tables exist.")
  (:report (lambda (condition stream)
             (format stream "dsh-tools: no ~a registered for runtime language ~s (known: ~a)"
                     (unsupported-runtime-language-error-table condition)
                     (unsupported-runtime-language-error-language condition)
                     (unsupported-runtime-language-error-known condition)))))

(define-condition sandbox-policy-missing-error (tools-error)
  ()
  (:default-initargs :code :sandbox-policy-missing)
  (:documentation
   "A confined PTC runtime is mounted and no sandbox policy service is.

The policy is what the runtime's confinement is resolved through, so a runtime
that advertises one without the service is a misconfiguration rather than a
degradation to full access.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "dsh-tools: confined PTC runtime requires sandboxPolicy" stream))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(define-condition not-lossless-before-projection-error (tools-error)
  ((name :initarg :name :reader not-lossless-before-projection-error-name)
   (subject :initarg :subject :reader not-lossless-before-projection-error-subject)
   (projection :initarg :projection
               :reader not-lossless-before-projection-error-projection))
  (:default-initargs :code :not-lossless-before-projection)
  (:documentation
   "A tool member a projection has to read is not losslessly JSON.

One class for the three sites because it is one admission: a tool's parameters or
output schema must survive the snapshot a model-facing schema, an SDK stub, or
the wire schema is built from, and SUBJECT and PROJECTION name which member and
which consumer.")
  (:report (lambda (condition stream)
             (format stream "tool ~s ~a must be lossless JSON before ~a projection"
                     (not-lossless-before-projection-error-name condition)
                     (not-lossless-before-projection-error-subject condition)
                     (not-lossless-before-projection-error-projection condition)))))

(define-condition tool-output-declaration-error (tools-error)
  ((name :initarg :name :reader tool-output-declaration-error-name))
  (:default-initargs :code :tool-output-declaration)
  (:documentation
   "A registered definition declares no usable output contract.

The declaration is what the model-facing schema is derived from and what the
pipeline materializes against, so an absent or malformed one is refused at
registration rather than at the first call.")
  (:report (lambda (condition stream)
             (format stream "tool ~s must declare output { schema, render, presentationMeta? }"
                     (tool-output-declaration-error-name condition)))))

(define-condition tool-timeout-not-finite-error (tools-error)
  ((name :initarg :name :reader tool-timeout-not-finite-error-name))
  (:default-initargs :code :tool-timeout-not-finite)
  (:documentation
   "A registered definition's timeout is stated and is not a positive number.

An omitted timeout is legal, so only a stated-but-invalid one is refused, and the
refusal names the tool because registration is where the model's own schema
crosses into the registry.")
  (:report (lambda (condition stream)
             (format stream "tool ~s timeoutMs must be a positive finite number"
                     (tool-timeout-not-finite-error-name condition)))))

(define-condition reserved-tool-name-error (tools-error)
  ((name :initarg :name :reader reserved-tool-name-error-name))
  (:default-initargs :code :reserved-tool-name)
  (:documentation
   "A plugin names a tool the reserved PTC transport already owns.

Reserved unconditionally, because any agent may select a code mode for itself, so
a name free to take under the deployment default would collide the moment a
preset mounted.")
  (:report (lambda (condition stream)
             (format stream "tool name ~s is reserved for the PTC mode presentation transport and cannot be registered or shadowed"
                     (reserved-tool-name-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; Presentation and restriction
;;; ---------------------------------------------------------------------------

(define-condition present-as-unscoped-error (tools-error)
  ()
  (:default-initargs :code :present-as-unscoped)
  (:documentation
   "A presentation was declared on a context-global layer.

One declaration per scope is the rule, so a context-global presentation — which
would decide what every agent sees — is redirected to the `mode' config field.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tools.presentAs() requires a scoped context (agent.ctx): a context-global presentation is the `mode` config field on the tools row"
                           stream))))

(define-condition present-as-conflict-error (tools-error)
  ((mode :initarg :mode :reader present-as-conflict-error-mode)
   (existing :initarg :existing :reader present-as-conflict-error-existing))
  (:default-initargs :code :present-as-conflict)
  (:documentation
   "A scope already declares a presentation and is asked to declare another.

Two answers to \"which form does the model see\" is a contradiction rather than a
merge, so the second declaration is refused.  Both names are stored already
spelled the way a model-facing text shows them; see the file header.")
  (:report (lambda (condition stream)
             (format stream "tools.presentAs(\"~a\") conflicts with \"~a\" already declared for this scope; one composition selects one presentation"
                     (present-as-conflict-error-mode condition)
                     (present-as-conflict-error-existing condition)))))

(define-condition restrict-unscoped-error (tools-error)
  ()
  (:default-initargs :code :restrict-unscoped)
  (:documentation
   "A restriction was declared on a context-global layer.

A global restriction would mask every agent at once, so the refusal points at the
per-agent denial that says what the caller meant.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tools.restrict() requires a scoped context (agent.ctx): a context-global restriction would mask every agent — deny the tool for the intended agent instead"
                           stream))))

(define-condition restrict-empty-filter-error (tools-error)
  ()
  (:default-initargs :code :restrict-empty-filter)
  (:documentation
   "A restriction states neither an allow list nor a deny list.

An empty filter is almost always a materialized-empty-config bug rather than an
intention, so it is refused rather than accepted as a no-op.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tools.restrict({}) is a no-op: pass `allow` and/or `deny` (an empty filter is almost always a materialized-empty-config bug)"
                           stream))))

(define-condition restrict-reserved-name-error (tools-error)
  ((name :initarg :name :reader restrict-reserved-name-error-name))
  (:default-initargs :code :restrict-reserved-name)
  (:documentation
   "A restriction names the reserved PTC transport.

The transport never enters the filterable layers, so restricting it could not
work; what a caller means is an end-capability tool, and the refusal says so.")
  (:report (lambda (condition stream)
             (format stream "tools.restrict() cannot name reserved PTC mode presentation transport ~s; restrict end-capability tools instead"
                     (restrict-reserved-name-error-name condition)))))

(define-condition restrict-unknown-global-tools-error (tools-error)
  ((unknown :initarg :unknown :reader restrict-unknown-global-tools-error-unknown)
   (known :initarg :known :reader restrict-unknown-global-tools-error-known))
  (:default-initargs :code :restrict-unknown-global-tools)
  (:documentation
   "A restriction names a tool that is not a global registration.

UNKNOWN holds the names in the order the caller wrote them, so the report's
plural suffix counts them and the known list is the separate KNOWN string, already
sorted and joined as the directive that builds it renders it.")
  (:report (lambda (condition stream)
             (format stream "tools.restrict() names unknown global tool~p ~{~s~^, ~}; known global tools: ~a"
                     (length (restrict-unknown-global-tools-error-unknown condition))
                     (restrict-unknown-global-tools-error-unknown condition)
                     (restrict-unknown-global-tools-error-known condition)))))

;;; ---------------------------------------------------------------------------
;;; The execution pipeline's own invariants
;;; ---------------------------------------------------------------------------

(define-condition missing-cancellation-state-error (tools-error)
  ()
  (:default-initargs :code :missing-cancellation-state)
  (:documentation
   "A pipeline phase read an execution the registry never prepared.

The registry mints the state once, when the call starts, and every later phase
reads that same object; a phase that cannot find it has been handed an execution
from somewhere else, which is a defect in the layer rather than a caller's
mistake.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool registry scheduler invariant violated: missing cancellation state"
                           stream))))

(define-condition unprepared-execution-error (tools-error)
  ()
  (:default-initargs :code :unprepared-execution)
  (:documentation
   "A pipeline phase read the deferred contexts of an execution that has none.

A body can defer a context, so the growable list exists from the call's start; a
phase that finds nothing has been handed an execution this registry did not
prepare, as with MISSING-CANCELLATION-STATE-ERROR.  The two are separate classes
because the sentence names which fact was missing, not which execution.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool registry scheduler invariant violated: unprepared execution"
                           stream))))

(define-condition post-execute-replaces-both-error (tools-error)
  ()
  (:default-initargs :code :post-execute-replaces-both)
  (:documentation
   "An accept decision replaces both the value and the content of a result.

The two are the native value and the model-facing projection of it, and replacing
both would leave the result's own pair inconsistent, so the decision is refused.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tools/post-execute accept decision cannot replace both value and content"
                           stream))))

(define-condition post-execute-replaces-failed-value-error (tools-error)
  ()
  (:default-initargs :code :post-execute-replaces-failed-value)
  (:documentation
   "An accept decision replaces the value of a result that already failed.

A failure carries no value to replace — the value member is absent by
construction — so the decision is refused rather than silently ignored.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tools/post-execute cannot replace the value of a failed result"
                           stream))))

;;; ---------------------------------------------------------------------------
;;; A `run_code' program's binding arguments
;;; ---------------------------------------------------------------------------

(define-condition tool-arguments-not-lossless-error (tools-error)
  ()
  (:default-initargs :code :tool-arguments-not-lossless)
  (:documentation
   "A binding call's argument is not losslessly JSON.

A program hands its own object over, which is the model's answer rather than a
wire one, so a value the durable log could not reproduce is refused with the
correction that says how to call the tool at all.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool arguments must be lossless JSON (call the tool with an arguments object, e.g. `{}`)"
                           stream))))

(define-condition tool-arguments-not-detachable-error (tools-error)
  ()
  (:default-initargs :code :tool-arguments-not-detachable)
  (:documentation
   "A binding call's argument cannot be detached a second time for the log.

The argument is snapshotted twice — once for the dispatch, once for the durable
record — so a value that survives the first snapshot and not the second is a
defect in the JSON layer rather than a caller's mistake.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool arguments could not be detached for durable logging"
                           stream))))

;;; ---------------------------------------------------------------------------
;;; The `run_code' program itself
;;; ---------------------------------------------------------------------------

(define-condition run-over-not-dispatched-error (tools-error)
  ((reason :initarg :reason :reader run-over-not-dispatched-error-reason)
   (name :initarg :name :reader run-over-not-dispatched-error-name))
  (:default-initargs :code :run-over-not-dispatched)
  (:documentation
   "A program called a binding after its run ended.

The run's signal carries the reason it is over, which is what tells the program
the budget expired or the caller cancelled; NAME is the binding it would have
dispatched.")
  (:report (lambda (condition stream)
             (format stream "run_code run is over (~a); ~a not dispatched"
                     (run-over-not-dispatched-error-reason condition)
                     (run-over-not-dispatched-error-name condition)))))

(define-condition run-over-result-discarded-error (tools-error)
  ((reason :initarg :reason :reader run-over-result-discarded-error-reason)
   (name :initarg :name :reader run-over-result-discarded-error-name))
  (:default-initargs :code :run-over-result-discarded)
  (:documentation
   "A program's binding settled after its run ended.

Distinct from RUN-OVER-NOT-DISPATCHED-ERROR: that one refuses to start work, this
one refuses to hand the program a value out of a run that no longer exists.  The
reason and the binding name are the same two facts.")
  (:report (lambda (condition stream)
             (format stream "run_code run is over (~a); ~a result discarded"
                     (run-over-result-discarded-error-reason condition)
                     (run-over-result-discarded-error-name condition)))))

(define-condition description-invalid-error (tools-error)
  ()
  (:default-initargs :code :description-invalid)
  (:documentation
   "A `run_code' call states no description, or states one that is blank.

The description is what the user-facing pending state shows, so a missing or
whitespace-only one is refused before a program exists.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "invalid description: expected a non-empty string" stream))))

(define-condition timeout-unsupported-error (tools-error)
  ()
  (:default-initargs :code :timeout-unsupported)
  (:documentation
   "A `run_code' call states a budget the mounted runtime does not support.

The runtime advertises its timeout capability, so a budget against a runtime with
none is a wrong lever rather than a value to clamp.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "timeoutMs is not available for this PTC runtime" stream))))

(define-condition timeout-invalid-error (tools-error)
  ()
  (:default-initargs :code :timeout-invalid)
  (:documentation
   "A `run_code' call states a budget that is not a positive finite number.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "invalid timeoutMs: expected a positive finite number" stream))))

(define-condition sandbox-permissions-unsupported-error (tools-error)
  ()
  (:default-initargs :code :sandbox-permissions-unsupported)
  (:documentation
   "A `run_code' call asks to escalate against a runtime that confines nothing.

The runtime advertises whether it has a standing sandbox mode, and an escalation
paired with no confinement has nothing to escalate from.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sandbox_permissions is not available for this PTC runtime"
                           stream))))

;;; ---------------------------------------------------------------------------
;;; The author-facing definition builder
;;; ---------------------------------------------------------------------------

(define-condition define-tool-defer-loading-error (tools-error)
  ((name :initarg :name :reader define-tool-defer-loading-error-name)
   (value :initarg :value :reader define-tool-defer-loading-error-value))
  (:default-initargs :code :define-tool-defer-loading)
  (:documentation
   "`defineTool' was given a `deferLoading' value other than `true'.

The contract is `deferLoading?: true' — stating `false' is the same as omitting
it, and any other value would be a request this port cannot honour.")
  (:report (lambda (condition stream)
             (format stream "defineTool(~a): deferLoading must be true when stated"
                     (define-tool-defer-loading-error-name condition)))))

(define-condition define-tool-timeout-error (tools-error)
  ((name :initarg :name :reader define-tool-timeout-error-name))
  (:default-initargs :code :define-tool-timeout)
  (:documentation
   "`defineTool' was given a timeout that is not a positive number.

Distinct from TOOL-TIMEOUT-NOT-FINITE-ERROR, which refuses the same fact at
registration: this one is the builder's own guard, and its sentence names the
call rather than the tool.")
  (:report (lambda (condition stream)
             (format stream "defineTool(~a): timeoutMs must be a positive finite number"
                     (define-tool-timeout-error-name condition)))))

(define-condition define-tool-retryable-error (tools-error)
  ((name :initarg :name :reader define-tool-retryable-error-name)
   (value :initarg :value :reader define-tool-retryable-error-value))
  (:default-initargs :code :define-tool-retryable)
  (:documentation
   "`defineTool' was given a `retryable' declaration that is neither T, NIL, nor
a predicate.

T means every body failure is retryable; a predicate is called with the original
condition and answers whether this one is.  NIL is the same as omitting the
option, and anything else would be a declaration the policy cannot honour.")
  (:report (lambda (condition stream)
             (format stream "defineTool(~a): retryable must be T, NIL, or a function of one argument, got ~s"
                     (define-tool-retryable-error-name condition)
                     (define-tool-retryable-error-value condition)))))

(define-condition tool-activation-error (harness.error)
  ((name :initarg :name :reader tool-activation-error-name))
  (:default-initargs
   :code "TOOL_ACTIVATION_FAILED"
   :message "cannot resolve availability of a tool")
  (:documentation
   "A tool's step-time availability condition failed.

The condition is a registration's `when', evaluated once per proposed step.  A
failure is not unavailability: it ends the turn with TOOL_ACTIVATION_FAILED
instead of quietly dropping the tool, because a deployment that cannot decide
whether a capability is offered must not guess.

A HARNESS.ERROR rather than a TOOLS-ERROR, matching the original's `HarnessError'
subclass: the code rides the durable result's error info, which a refusal on the
plain-error root deliberately does not.")
  (:report (lambda (condition stream)
             (format stream "cannot resolve availability of tool ~s"
                     (tool-activation-error-name condition)))))

(define-condition tool-executor-unavailable-error (harness.error)
  ()
  (:default-initargs
   :code "TOOL_EXECUTOR_UNAVAILABLE"
   :message "The selected tool executor is unavailable. Load an executor in this composition before running the agent.")
  (:documentation
   "The composition selected no tool executor.

Nothing may fall back to native execution: a deployment that did not mount an
executor has not decided how its tools run, and guessing would execute model calls
under a contract nobody chose."))

(define-condition tool-batch-execution-error (tools-error)
  ((cause :initarg :cause :reader tool-batch-execution-error-cause)
   (partial :initarg :partial :reader tool-batch-execution-error-partial))
  (:default-initargs :code :tool-batch-execution-failed)
  (:documentation
   "A batch failed internally after draining the calls it started.

PARTIAL is the batch result holding the outcomes that were committed, so the
owning step can repair missing log rows instead of pretending the batch never ran.
A TOOLS-ERROR rather than a HARNESS.ERROR, matching the original's plain `Error':
this failure is repaired by the step that dispatched the batch, never routed by
code to a surface."))

(define-condition tool-when-not-callable-error (tools-error)
  ((name :initarg :name :reader tool-when-not-callable-error-name))
  (:default-initargs :code :tool-when-not-callable)
  (:documentation
   "A registration's `when' option is not a function.

A truthy non-function would silently mean \"always available\", which is the one
answer a mistyped gate must not produce.")
  (:report (lambda (condition stream)
             (format stream "register(~a): :when must be a function of one argument"
                     (tool-when-not-callable-error-name condition)))))

(define-condition uncommitted-tool-calls-error (tools-error)
  ()
  (:default-initargs :code :uncommitted-calls)
  (:documentation
   "The scheduler settled fewer calls than it started, with nothing left in
flight to account for the difference.

An invariant of the schedule rather than a caller's mistake: every started body
either commits its model call or is recorded as skipped when the turn aborts.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "the tool scheduler settled fewer calls than it started" stream))))

(define-condition dispatch-timeout-error (tools-error)
  ((call-ids :initarg :call-ids :reader dispatch-timeout-error-call-ids)
   (seconds :initarg :seconds :reader dispatch-timeout-error-seconds))
  (:default-initargs :code :dispatch-timeout)
  (:documentation
   "A parallel tool group waited past its bound for a settled dispatch, so a tool
body never returned.

This port has no idle watchdog (see DISPATCH-POOL.LISP), so without this bound the
group — and the whole turn — would block forever: no `turn/end', no answer.  The
call identities are carried because they name exactly which body stalled.")
  (:report (lambda (condition stream)
             (format stream "tool dispatch timed out after ~a s waiting for a parallel tool body; no result from ~{~a~^, ~}"
                     (dispatch-timeout-error-seconds condition)
                     (dispatch-timeout-error-call-ids condition)))))

(define-condition tool-executor-conflict-error (tools-error)
  ((existing :initarg :existing :reader tool-executor-conflict-error-existing))
  (:default-initargs :code :tool-executor-conflict)
  (:documentation
   "A composition stated a second executor for the same deployment.

One executor per deployment is the whole contract: two would make \"which form does
the model see\" undecidable, and the first one is already answering requests by the
time the second would take over.")
  (:report (lambda (condition stream)
             (format stream "a tool executor is already selected (~a)"
                     (tool-executor-conflict-error-existing condition)))))
