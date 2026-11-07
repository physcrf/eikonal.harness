;;;; index.lisp --- the compaction capability seam
;;;;
;;;; Port of `compaction/src/index.ts'.  COMPACTION-ENGINE is the seam's one
;;;; abstract service, registered as the `compaction' service: subclass it,
;;;; implement the abstract members, and load the subclass as a plugin.  A
;;;; backend owns trigger policy, retention, and summarization, and may consume a
;;;; separate measurement service.  One implementation per context; loading a
;;;; second fails, which is cordis' standard duplicate-service behavior.  The
;;;; basic backend lives in `@deepseek-ai/dsh-compaction-basic' /
;;;; EIKONAL.HARNESS.COMPACTION.COMPACTION-BASIC.
;;;;
;;;; Implementations must honor these semantics, carried verbatim from the
;;;; original:
;;;;
;;;;   - A successful run replaces the selected surface span with one summary
;;;;     node and prevents concurrent compaction of the same session.  The
;;;;     replacement user message uses COMPACT-CHECKPOINT-SOURCE with the
;;;;     transaction identity, so consumers recognize and correlate it
;;;;     independently of the backend.
;;;;   - Automatic compaction considers one explicit trigger.  Pressure policy
;;;;     uses the latest durable routed request, while context-overflow policy
;;;;     may force a useful balanced reduction even below the normal threshold.
;;;;     A single oversized retained unit or request envelope cannot be repaired
;;;;     through surface compaction.
;;;;   - Manual compaction synchronously starts an idle task before any
;;;;     asynchronous work, selects a useful range without writing on a no-op,
;;;;     then appends a standalone `compaction/start' before summarization.  That
;;;;     durable marker is the compaction lock until one `compaction/end' attempt.
;;;;     Later waking prompts remain accepted in FIFO order and start only after
;;;;     the optional durability checkpoint and idle-task settlement.  Context
;;;;     injected while the summary runs may sit between the marker pair; only
;;;;     the selected span must remain stable.
;;;;   - A forced region compaction names an inclusive span by surface position,
;;;;     not numeric seq order (replacements can make visible seqs
;;;;     non-monotonic).  Both edges must be balanced so assistant tool calls
;;;;     remain paired with their results.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The service name is the symbol COMPACTION, not the string "compaction"
;;;;     `super(ctx, \'compaction\')' names the service with a string and a
;;;;     consumer reads it as the property `ctx.compaction'.  This port resolves a
;;;;     service by the name it was registered under and its convention for a
;;;;     camelCase property is a kebab-case symbol, so the name is
;;;;     +COMPACTION-SERVICE-NAME+.
;;;;   The abstract members are generic functions
;;;;     `compactIfNeeded', `compactNow', and `compactRegion' are TypeScript
;;;;     `abstract' methods, so a provider that omits one is a build failure;
;;;;     nothing is abstract here, so each is a generic function whose base method
;;;;     refuses through UNIMPLEMENTED-OPERATION-ERROR.
;;;;   The abstract-erasure guard is a :BEFORE method
;;;;     `new CompactionEngine()' is a compile error upstream.  A `defservice'
;;;;     class is a plugin that constructs an instance, so the guard is a :BEFORE
;;;;     method on the seam that refuses an instance of exactly the seam class and
;;;;     leaves every subclass alone.  It also pins the registered name, so a
;;;;     subclass is reachable as `compaction' whatever it is called.
;;;;   The three members are synchronous and answer the value
;;;;     The original's members are `async' and answer promises; there is no event
;;;;     loop here, so each answers its result directly and signals instead of
;;;;     rejecting.  A `CompactionResult | null' is a result plist or NIL.
;;;;   The caller's signal is an explicit argument
;;;;     `signal' is an `AbortSignal' upstream and an optional
;;;;     EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL here, named in docstrings only — the seam
;;;;     reads no signal, so that dependency stays off this package.
;;;;   `CommandId' is a string and the brand is not ported
;;;;     See brand.lisp.  A signature that carried `CommandId' carries a string.
;;;;   The `declare module' augmentation is not ported
;;;;     The `Context' merge and the `compaction/summary-error' waterfall listener
;;;;     are compile-time declarations with no runtime counterpart; a consumer
;;;;     resolves the service by +COMPACTION-SERVICE-NAME+.  The listener is the
;;;;     seam's one event a backend implements, so it is documented on
;;;;     COMPACT-IF-NEEDED's recovery path rather than declared here.
;;;;
;;;; `@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
;;;; checkout, so `invariant.ts' and its spec have no counterpart: the companion
;;;; registered durable-goal-stream checks with a diagnostics service this port
;;;; does not provide.

(in-package #:eikonal.harness.compaction.compaction)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +compaction-service-name+ 'compaction
  "The name the compaction engine registers under, as a context key.

See EIKONAL.HARNESS.SHELL.SHELL's +SHELL-SERVICE-NAME+ for why this port's service names are
symbols a consumer imports rather than strings it spells.")

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice compaction-engine (cordis:service)
    ()
  :provide +compaction-service-name+
  :documentation
  "Abstract compaction service, registered as the `compaction' service.

Subclass it, implement the abstract methods, and load the subclass as a plugin.
One implementation per context: mounting a second fails on a duplicate service
registration.  Mounting the seam itself fails loud at load (see
ABSTRACT-COMPACTION-ENGINE-ERROR), which is the guard a build-time `abstract'
buys.")

(defmethod initialize-instance :before ((engine compaction-engine)
                                        &key name &allow-other-keys)
  "Refuse a bare seam instance, and pin the name every engine registers under.

An instance of exactly this class is the abstract seam mounted as a composition
row.  A subclass is a real implementation, so it passes.

The name is pinned here for the reason EIKONAL.HARNESS.SHELL.SHELL pins its own: the base
registers under `compaction' whatever a subclass is called, so a consumer that
reads +COMPACTION-SERVICE-NAME+ finds whichever provider is loaded.  The caller's
NAME is read from the keyword arguments, because a :BEFORE method runs before the
slot initargs are stored."
  (when (eq (class-of engine) (find-class 'compaction-engine))
    (error 'abstract-compaction-engine-error))
  (unless name
    (setf (cordis:service-name engine) +compaction-service-name+)))

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))

(defgeneric compaction-engine-compact-if-needed (engine agent trigger signal)
  (:documentation
   "Consider automatic compaction for one explicit TRIGGER, answering a result or NIL.

AGENT is the context owning the session surface and routing options, as
VOCABULARY.LISP spells one; TRIGGER is `:pressure' or `:context-overflow'; and
SIGNAL is the cancellation a model-backed implementation must forward.  Answers
NIL when no safe range can be compacted.

A backend may recover a failed summary request by synchronously recording a
durable change to its selected input: `compaction/summary-error' is a waterfall
listener whose payload names the session, the selected message events in request
order, the summarizer's failure, and the optional signal.  A listener returns T
only after making progress, and the provider re-derives and re-prices the
selection before retrying; decisions survive a later summary failure or
cancellation.")
  (:method ((engine compaction-engine) agent trigger signal)
    (declare (ignore agent trigger signal))
    (%unimplemented engine 'compact-if-needed)))

(defgeneric compaction-engine-compact-now (engine agent signal &optional source-command-id)
  (:documentation
   "Explicitly compact useful history even below automatic pressure thresholds.

AGENT is the idle agent whose durable history should be compacted; SIGNAL is the
cancellation scoped to this request; and SOURCE-COMMAND-ID is the initiating
command identity for a manual compaction.  Answers a result, or NIL when no safe
useful range exists.  Signals MANUAL-COMPACTION-ERROR for an expected busy,
agent-cancellation, changed-span, summarization/shrink, commit-stage, or
persistence failure, and an aborted request preserves its exact abort reason.
Failed attempts remain visible in the log.")
  (:method ((engine compaction-engine) agent signal &optional source-command-id)
    (declare (ignore agent signal source-command-id))
    (%unimplemented engine 'compact-now)))

(defgeneric compaction-engine-compact-region (engine start end agent &optional signal)
  (:documentation
   "Forcibly compact a range of surface nodes into a single summary node.

START and END name an inclusive span by surface position, not numeric seq order;
replacements can make visible seqs non-monotonic.  Both edges must be balanced so
assistant tool calls remain paired with their results — use
TOOL-PAIRING-BALANCED-BEFORE and TOOL-PAIRING-BALANCED-AFTER for the edge checks.
AGENT's session is the one mutated, and its routing options guide summarization;
SIGNAL is the optional cancellation a model-backed implementation must forward.
Signals when compaction is active or the range is missing, reversed, or
unbalanced.  Answers the appended event seqs, summary, replaced range, and token
accounting, and the replacement user message uses COMPACT-CHECKPOINT-SOURCE with
the transaction's identity.")
  (:method ((engine compaction-engine) start end agent &optional signal)
    (declare (ignore start end agent signal))
    (%unimplemented engine 'compact-region)))
