;;;; index.lisp --- the compaction capability seam
;;;;
;;;; Port of `compaction/src/index.ts', and of the Cordis service shape into a
;;;; native one.
;;;;
;;;; COMPACTION-ENGINE is the seam's one abstract service, provided to the
;;;; surrounding tree under the `compaction' key: subclass it, implement the
;;;; abstract members, and mount the subclass as one native service.  One
;;;; implementation per tree key is a property of the adapter's `:provide' step,
;;;; which is what makes a second implementation fail on the tree key.  The basic
;;;; backend lives in EIKONAL.HARNESS.NATIVE.COMPACTION-BASIC.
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
;;;; Differences from the original, and from the legacy Cordis port:
;;;;
;;;;   The service name is the symbol COMPACTION, not the string "compaction"
;;;;     `super(ctx, 'compaction')' names the service with a string and a
;;;;     consumer reads it as the property `ctx.compaction'.  This port resolves a
;;;;     service by the name it was registered under and its convention for a
;;;;     camelCase property is a kebab-case symbol, so the name is
;;;;     +COMPACTION-SERVICE-NAME+, imported from the legacy package and
;;;;     re-exported here so both spellings name one symbol.
;;;;   The abstract members are generic functions
;;;;     `compactIfNeeded', `compactNow', and `compactRegion' are TypeScript
;;;;     `abstract' methods, so a provider that omits one is a build failure;
;;;;     nothing is abstract here, so each is a generic function whose base
;;;;     method refuses through UNIMPLEMENTED-OPERATION-ERROR.
;;;;   The abstract-erasure guard is a :BEFORE method
;;;;     `new CompactionEngine()' is a compile error upstream.  A native service
;;;;     class is constructed by a composition row, so the guard is a :BEFORE
;;;;     method on the seam that refuses an instance of exactly the seam class and
;;;;     leaves every subclass alone.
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
;;;;   The class is a plain native service, not a `cordis:service'
;;;;     The tree still provides a legacy provider, so the adapter maps this
;;;;     class onto +COMPACTION-SERVICE-NAME+; a framework service would be
;;;;     activated a second time by that provide (see
;;;;     docs/migration-playbook.md §2.8).  ACTIVATE keeps every disposer and
;;;;     DEACTIVATE runs them in reverse, the contract every native seam keeps
;;;;     even when the list is empty.
;;;;   The legacy protocol is bridged both ways
;;;;     The legacy package's three generics are specialized on this class, and
;;;;     this file's generics on the legacy class, so a consumer that has not
;;;;     switched its imports (and the legacy provider the tree still mounts)
;;;;     and a native consumer meet whichever object they hold.  The bridge goes
;;;;     away with the legacy package.
;;;;
;;;; `@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
;;;; checkout, so `invariant.ts' and its spec have no counterpart: the companion
;;;; registered durable-goal-stream checks with a diagnostics service this port
;;;; does not provide.

(in-package #:eikonal.harness.native.compaction)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------
;; +COMPACTION-SERVICE-NAME+ is imported from the legacy package: the row's
;; `:provide' alist maps this service onto that exact symbol, so both sides must
;; name one symbol.  It is re-exported above.

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service compaction-engine
    (:documentation
     "Abstract compaction service, provided to the surrounding tree as `compaction'.

Subclass it, implement the abstract members, and mount the subclass as one native
service.  One implementation per tree key: the adapter's provide of
+COMPACTION-SERVICE-NAME+ refuses a second one, which is the same
one-provider-per-context rule the source got from Cordis' duplicate-service guard.

A native provider's own service name is what the native context knows it by, so
the adapter's `:provide' entry maps that name onto +COMPACTION-SERVICE-NAME+; two
native providers may coexist in one native context, and only the tree key is
shared.  Constructing the seam itself fails loud (see
ABSTRACT-COMPACTION-ENGINE-ERROR), which is the guard the original's
abstract-erasure check buys.

DISPOSERS is what ACTIVATE recorded and DEACTIVATE runs in reverse.  The abstract
seam owns no registration of its own, so the list starts empty; a concrete
provider that registers something pushes each disposer here.  The seam has no
service dependency of its own, so the native service's own name and dependency
list are its only constructor defaults.")
  ((disposers :initform '() :accessor compaction-engine-disposers)))

(defmethod initialize-instance :before ((engine compaction-engine)
                                        &key &allow-other-keys)
  "Refuse a bare seam instance.

An instance of exactly this class is the abstract seam mounted as a composition
row, which the original refuses in its constructor.  A subclass is a real
implementation, so it passes."
  (when (eq (class-of engine) (find-class 'compaction-engine))
    (error 'abstract-compaction-engine-error)))

(defmethod activate ((engine compaction-engine))
  "Start ENGINE and reset the disposer list.

The abstract seam owns no registration of its own, so the list starts empty.  A
concrete engine that registers something pushes each disposer here and DEACTIVATE
runs them reversed; the empty case is still the same contract, which is what
makes a partial ACTIVATE safe to roll back."
  (setf (compaction-engine-disposers engine) '())
  engine)

(defmethod deactivate ((engine compaction-engine))
  "Run every disposer ENGINE owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because the
abstract seam registers nothing.  A concrete engine's disposers run newest-first
and the list is cleared afterwards."
  (dolist (dispose (reverse (compaction-engine-disposers engine)))
    (funcall dispose))
  (setf (compaction-engine-disposers engine) '())
  (values))

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))

;;; ---------------------------------------------------------------------------
;;; The abstract members
;;; ---------------------------------------------------------------------------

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

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, legacy provider -> native consumer
;;; ---------------------------------------------------------------------------
;;; BASIC-COMPACTION-ENGINE is still a legacy system and a composition still
;;; provides its instance under +COMPACTION-SERVICE-NAME+.  A native consumer (the
;;; /compact command and the ported backends' own tests) calls the generics
;;; defined above on whatever object the tree provides, so each one dispatches a
;;; legacy provider through the legacy generic.  The forwarding is one method per
;;; operation, with the same lambda list, so no call shape moves.

(defmethod compaction-engine-compact-if-needed
    ((engine eikonal.harness.compaction.compaction:compaction-engine)
     agent trigger signal)
  (eikonal.harness.compaction.compaction:compaction-engine-compact-if-needed
   engine agent trigger signal))

(defmethod compaction-engine-compact-now
    ((engine eikonal.harness.compaction.compaction:compaction-engine)
     agent signal &optional source-command-id)
  (eikonal.harness.compaction.compaction:compaction-engine-compact-now
   engine agent signal source-command-id))

(defmethod compaction-engine-compact-region
    ((engine eikonal.harness.compaction.compaction:compaction-engine)
     start end agent &optional signal)
  (eikonal.harness.compaction.compaction:compaction-engine-compact-region
   engine start end agent signal))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, native provider -> legacy consumer
;;; ---------------------------------------------------------------------------
;;; The tree row is not swapped yet, so a legacy consumer may still call the
;;; legacy generic on a native provider the adapter provided.  Each legacy generic
;;; therefore dispatches a native provider through the native generic above.  A
;;; legacy handler also keeps catching the legacy condition a native provider
;;; signals, because the refusal family is imported, not re-authored.
;;;
;;; Both directions are one file because they are one seam, and both go away with
;;; the legacy package.

(defmethod eikonal.harness.compaction.compaction:compaction-engine-compact-if-needed
    ((engine compaction-engine) agent trigger signal)
  (compaction-engine-compact-if-needed engine agent trigger signal))

(defmethod eikonal.harness.compaction.compaction:compaction-engine-compact-now
    ((engine compaction-engine) agent signal &optional source-command-id)
  (compaction-engine-compact-now engine agent signal source-command-id))

(defmethod eikonal.harness.compaction.compaction:compaction-engine-compact-region
    ((engine compaction-engine) start end agent &optional signal)
  (compaction-engine-compact-region engine start end agent signal))
