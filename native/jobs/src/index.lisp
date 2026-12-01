;;;; index.lisp --- the background-job capability seam
;;;;
;;;; Port of `jobs/jobs/src/index.ts'.  JOB-REGISTRY is the seam's one abstract
;;;; service, registered as the `jobs' service: subclass it, implement the
;;;; abstract members, and mount the subclass as a native service.  One
;;;; implementation per tree key: the compat adapter's provide step refuses a
;;;; second one, which is the tree-level form of cordis' duplicate-service
;;;; behavior.  The process-local registry lives in `@deepseek-ai/dsh-jobs-local' /
;;;; EIKONAL.HARNESS.JOBS.JOBS-LOCAL and is still mounted from the tree row.
;;;;
;;;; Implementations must honor these semantics, carried verbatim from the
;;;; original:
;;;;
;;;;   - Registrations outlive producer and controller fibers.  Owner and service
;;;;     disposal cancel live work and await compliant producers; a throwing
;;;;     teardown cancel force-fails only the record.  Teardown cancellation also
;;;;     marks the record reported, because a record its owner is being destroyed
;;;;     for has no reader left.
;;;;   - Owned-job access is fenced by the owner's session id.  Ids are predictable,
;;;;     so authorization — not secrecy — is the boundary.
;;;;   - Settlement is first-wins: one terminal record, released waiters, and one
;;;;     round of contained listener notification, even against a late producer
;;;;     outcome.  Completion is announced last, after the record is committed and
;;;;     every other observer of the settlement has seen it, because a reporter may
;;;;     open a model turn synchronously.
;;;;   - START refuses work while no attached job controller serves the spec's
;;;;     owner, so a producer cannot start work that owner cannot collect or stop.
;;;;     One registry serves every composition in the process, so this question —
;;;;     and completion-listener delivery — is owner-relative rather than
;;;;     process-wide: registrations made from an unscoped context serve every
;;;;     owner, and registrations made under an agent composition's scope serve
;;;;     exactly the agents composed under it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service name is the symbol JOBS, not the string "jobs"
;;;;     `super(ctx, \'jobs\')' names the service with a string and a consumer reads
;;;;     it as the property `ctx.jobs'.  This port resolves a service by the name it
;;;;     was registered under and its convention for a camelCase property is a
;;;;     kebab-case symbol, so the name is +JOBS-SERVICE-NAME+, imported from the
;;;;     legacy package and re-exported here so both spellings name one symbol.
;;;;   The abstract members are generic functions
;;;;     `start', `list', `get', `read', `kill', `wait', `onJobDone',
;;;;     `onJobsChanged', and `attachController' are TypeScript `abstract' methods,
;;;;     so a provider that omits one is a build failure; nothing is abstract here,
;;;;     so each is a generic function whose base method refuses through
;;;;     UNIMPLEMENTED-OPERATION-ERROR.
;;;;   The abstract constructor guard is a :BEFORE method
;;;;     `if (new.target === JobRegistry) throw' is the abstract erasure guard.  A
;;;;     `defservice' class is a plugin that constructs an instance, so the guard is
;;;;     an :BEFORE method on the seam that refuses an instance of exactly the seam
;;;;     class and leaves every subclass alone.
;;;;   `wait' answers the snapshot directly and blocks
;;;;     The original's `async wait' answers a promise; there is no event loop here,
;;;;     so JOB-REGISTRY-WAIT blocks until settlement or the bound and answers the
;;;;     snapshot.  The caller's signal cancels the WAIT (not the job), as upstream.
;;;;   The three registration entries take the caller's context
;;;;     `onJobDone', `onJobsChanged', and `attachController' file into `this.ctx'
;;;;     upstream, which Cordis' traceable proxy rebinds to the caller.  There is no
;;;;     proxy here, so CTX is an explicit first argument — the convention
;;;;     EIKONAL.HARNESS.CORE.AGENT, EIKONAL.HARNESS.CORE.SESSION, and
;;;;     EIKONAL.HARNESS.CORE.TOOLS follow.
;;;;   A disposer is a plain function
;;;;     `() => void' and `() => disposer' are the same Common Lisp function; the
;;;;     optional `signal' argument of `wait' is a
;;;;     EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL, named in docstrings only — the seam reads no
;;;;     signal, so that dependency stays off this package.
;;;;   `JobId' is a string and the brand is not ported
;;;;     See vocabulary.lisp.  A signature that carried `JobId' carries a string.
;;;;   The `declare module' augmentation is not ported
;;;;     `interface Context { jobs: JobRegistry }' is a compile-time declaration
;;;;     with no runtime counterpart; a consumer resolves the service by
;;;;     +JOBS-SERVICE-NAME+.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with `:provide' becomes JOB-REGISTRY, a plain
;;;;     DEFINE-SERVICE class that does NOT inherit `cordis:service': the adapter
;;;;     provides the instance under the consumer-visible key, and a framework
;;;;     service would be activated a second time by that provide.  The seam has no
;;;;     service dependency of its own — the registering context is an explicit
;;;;     argument to the three registration entries — so the native service's own
;;;;     name is its only constructor default.  ACTIVATE resets the disposer list
;;;;     and DEACTIVATE runs it reversed; the abstract seam records nothing, so the
;;;;     list is empty and the empty case is still the contract.
;;;;   The legacy protocol is bridged both ways
;;;;     The legacy package's generic functions are specialized on this class, and
;;;;     this file's generics on the legacy class, so a consumer that has not
;;;;     switched its imports (and the tree row that still mounts
;;;;     LOCAL-JOB-REGISTRY) and a native consumer meet whichever object they hold.
;;;;     The bridge goes away with the legacy package.
;;;;
;;;; `@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
;;;; checkout, so `invariant.ts' and its spec have no counterpart: the companion
;;;; registered snapshot checks with a diagnostics service this port does not
;;;; provide.

(in-package #:eikonal.harness.native.jobs)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------
;;; +JOBS-SERVICE-NAME+ is imported from the legacy package: the row's `:provide'
;;; alist maps this service onto that exact symbol, so both sides must name one
;;; symbol.  It is re-exported above.

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service job-registry
    (:documentation
     "Abstract background job registry, registered as the `jobs' service.

Subclass it, implement the abstract members, and mount the subclass as a native
service.  One implementation per tree key: the compat adapter's provide of
+JOBS-SERVICE-NAME+ refuses a second one.  Constructing the seam itself fails loud
(see ABSTRACT-JOB-REGISTRY-ERROR), which is the guard the original's abstract-erasure
check buys.

The class is a plain native service, not a Cordis service: a composition constructs
a registry and the adapter provides it to the surrounding tree under
+JOBS-SERVICE-NAME+, which is why the seam also pins no framework service name.
The service has no dependency of its own; the registering context arrives as an
explicit argument to ON-JOB-DONE, ON-JOBS-CHANGED, and ATTACH-CONTROLLER.")
  ((disposers :initform '() :accessor job-registry-disposers)))

(defmethod initialize-instance :before ((registry job-registry)
                                        &key name &allow-other-keys)
  "Refuse a bare seam instance.

An instance of exactly this class is the abstract seam mounted as a composition
row, which the original refuses in its constructor.  A subclass is a real
implementation, so it passes.  The name is the DEFINE-SERVICE default of a
subclass, `:JOB-REGISTRY', which is the name the adapter's `:provide' mapping
resolves before mapping it onto +JOBS-SERVICE-NAME+."
  (declare (ignore name))
  (when (eq (class-of registry) (find-class 'job-registry))
    (error 'abstract-job-registry-error)))

(defmethod activate ((registry job-registry))
  "Start REGISTRY and reset the disposer list.

The abstract seam owns no registration of its own, so the list starts empty.  A
concrete registry that registers something pushes each disposer here and
DEACTIVATE runs them reversed; the empty case is still the same contract, which is
what makes a partial ACTIVATE safe to roll back."
  (setf (job-registry-disposers registry) '())
  registry)

(defmethod deactivate ((registry job-registry))
  "Run every disposer REGISTRY owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state for the seam and
for a registry whose registrations are effects of the caller's context rather than
of this object."
  (dolist (dispose (reverse (job-registry-disposers registry)))
    (funcall dispose))
  (setf (job-registry-disposers registry) '())
  (values))

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))

(defgeneric job-registry-start (registry spec)
  (:documentation
   "Preflight access, validation, owner cleanup, and admission, then start and
register work atomically.

SPEC is a producer declaration as the vocabulary file spells it.  Any preflight
rejection leaves no job id or execution resource; a throwing starter leaves
nothing registered.  Answers the registry-issued `<kind>-N' id (a string).")
  (:method ((registry job-registry) spec)
    (declare (ignore spec))
    (%unimplemented registry 'start)))

(defgeneric job-registry-update-progress (registry id line)
  (:documentation
   "Replace the live progress line of ID's job, or clear it with NIL.

A settled job ignores the call: its terminal reason travels in the outcome detail,
and its progress line was cleared at settlement.")
  (:method ((registry job-registry) id line)
    (declare (ignore id line))
    (%unimplemented registry 'update-progress)))

(defgeneric job-registry-list (registry &optional caller)
  (:documentation
   "List caller-owned and unowned jobs in registration order, without exposing
another session's labels.

CALLER is the reading agent; a non-agent caller sees only unowned jobs.  Answers a
fresh list of snapshots.")
  (:method ((registry job-registry) &optional caller)
    (declare (ignore caller))
    (%unimplemented registry 'list)))

(defgeneric job-registry-get (registry id &optional caller)
  (:documentation
   "Answer a non-consuming snapshot of ID without changing its read cursor or
notice state.  Signals for an unknown or foreign job.

CALLER is the reading agent, checked against the owner.")
  (:method ((registry job-registry) id &optional caller)
    (declare (ignore id caller))
    (%unimplemented registry 'get)))

(defgeneric job-registry-read (registry id &optional caller)
  (:documentation
   "Read ID's next stream delta, or its idempotent final output after settlement.
A terminal read marks the job reported.  Signals for an unknown or foreign job.

CALLER is the reading agent, checked against the owner.  Answers `(:TEXT … :SNAPSHOT …)'.")
  (:method ((registry job-registry) id &optional caller)
    (declare (ignore id caller))
    (%unimplemented registry 'read)))

(defgeneric job-registry-append-output (registry id text &key channel gap-before)
  (:documentation
   "Append TEXT to ID's bounded output ring, answering whether it changed anything.

The ring is the registry-owned buffer a reader with no producer cursor reads; its
cap is the job's output limit.  CHANNEL names the stream (stdout, stderr, …) and
GAP-BEFORE marks a chunk that follows already-evicted bytes.")
  (:method ((registry job-registry) id text &key channel gap-before)
    (declare (ignore id text channel gap-before))
    (%unimplemented registry 'append-output)))

(defgeneric job-registry-peek-output (registry id &optional caller)
  (:documentation
   "Read ID's unread output without claiming it.

The completion notice asks this before deciding whether to inline the output; a
tool read afterwards claims exactly what was peeked instead of losing it.")
  (:method (registry id &optional caller)
    (declare (ignore id caller))
    (%unimplemented registry 'peek-output)))

(defgeneric job-registry-claim-peeked-output (registry id &optional caller)
  (:documentation
   "Take ID's peeked output so no other reader reports it.

Answers the claimed text, or the empty string when nothing was peeked.")
  (:method (registry id &optional caller)
    (declare (ignore id caller))
    (%unimplemented registry 'claim-peeked-output)))

(defgeneric job-registry-read-output (registry id &optional from)
  (:documentation
   "Read ID's retained output from byte offset FROM, without consuming it.

Answers the ring's read: `(:CHUNKS … :NEXT … :LOSSY …)'.  A reader may read the
same bytes again, which is what lets a UI and a model follow one job.")
  (:method ((registry job-registry) id &optional from)
    (declare (ignore id from))
    (%unimplemented registry 'read-output)))

(defgeneric job-registry-kill (registry id &optional caller reason)
  (:documentation
   "Request cancellation, then mark ID stopping and reported.  A producer throw
propagates without changing job state.  Signals for an unknown or foreign job.

CALLER is the killing agent, checked against the owner; REASON is a logged reason
forwarded to the producer.  Answers `:REQUESTED' for live work, otherwise
`:ALREADY-FINISHED'.")
  (:method ((registry job-registry) id &optional caller reason)
    (declare (ignore id caller reason))
    (%unimplemented registry 'kill)))

(defgeneric job-registry-wait (registry id timeout-ms &optional caller signal)
  (:documentation
   "Wait for ID's settlement or TIMEOUT-MS without cancelling the job.

Caller abort cancels the WAIT only, and after settlement the terminal snapshot
wins so a notice suppressed for this waiter is still delivered.  Signals for
invalid, unknown, or foreign input.  Answers the snapshot at settlement or timeout.

TIMEOUT-MS is a positive finite wait bound in milliseconds and CALLER is the
waiting agent, checked against the owner.  SIGNAL is the optional cancellation of
the wait itself, a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL carried untouched.")
  (:method ((registry job-registry) id timeout-ms &optional caller signal)
    (declare (ignore id timeout-ms caller signal))
    (%unimplemented registry 'wait)))

(defgeneric job-registry-on-job-done (registry ctx listener)
  (:documentation
   "Register an effect-scoped completion LISTENER through CTX.

CTX is the registering context — the port's answer for the original's traceable
`this.ctx', which Cordis rebinds to the caller and which a Common Lisp call passes
explicitly (see EIKONAL.HARNESS.CORE.SYSTEM-PROMPT).  It decides both the scope whose owners
the listener hears and the fiber that owns the registration.  LISTENER is a
function of `(snapshot owner)' called with each terminal snapshot of those owners.
Every listener is contained and never awaited.  No listener runs after service
disposal.  Answers the exact disposer that unregisters it.")
  (:method ((registry job-registry) ctx listener)
    (declare (ignore ctx listener))
    (%unimplemented registry 'on-job-done)))

(defgeneric job-registry-on-jobs-changed (registry ctx listener)
  (:documentation
   "Register an effect-scoped observer of visible-set changes through CTX.

CTX decides the scope whose owners the observer hears, as ON-JOB-DONE does.
LISTENER is a function of `(owner)' called after every commit that changes what
LIST is for that owner — registration, every stopping transition, settlement,
owner-disposal removal, and the emptying that service disposal commits — so an
observer re-reads rather than accumulating deltas.  Delivery is owner-relative on
the same terms as ON-JOB-DONE; an `undefined' owner means an unowned job changed.
Listeners are contained and never awaited.  Answers the exact disposer.")
  (:method ((registry job-registry) ctx listener)
    (declare (ignore ctx listener))
    (%unimplemented registry 'on-jobs-changed)))

(defgeneric job-registry-attach-controller (registry ctx name)
  (:documentation
   "Attach an effect-scoped controller through CTX that can read and stop jobs.

CTX decides the scope the controller serves, as ON-JOB-DONE does.  START refuses an
owner no attached controller serves.  NAME is a diagnostic label; duplicate names
remain independent.  Answers the exact disposer that detaches it.")
  (:method ((registry job-registry) ctx name)
    (declare (ignore ctx name))
    (%unimplemented registry 'attach-controller)))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, legacy provider -> native consumer
;;; ---------------------------------------------------------------------------
;;; The tree row is not swapped yet, so a native consumer is still handed the
;;; legacy LOCAL-JOB-REGISTRY the standard driver mounts.  Every native generic
;;; therefore dispatches the legacy class through the legacy generic of the same
;;; role, so both spellings see one registry.  The legacy package stays a
;;; dependency for exactly this reason: it owns +JOBS-SERVICE-NAME+, the class,
;;; and the operations being forwarded.  The bridge goes away with it.

(defmethod job-registry-start
    ((registry eikonal.harness.jobs.jobs:job-registry) spec)
  (eikonal.harness.jobs.jobs:job-registry-start registry spec))

(defmethod job-registry-update-progress
    ((registry eikonal.harness.jobs.jobs:job-registry) id line)
  (eikonal.harness.jobs.jobs:job-registry-update-progress registry id line))

(defmethod job-registry-list
    ((registry eikonal.harness.jobs.jobs:job-registry) &optional caller)
  (eikonal.harness.jobs.jobs:job-registry-list registry caller))

(defmethod job-registry-get
    ((registry eikonal.harness.jobs.jobs:job-registry) id &optional caller)
  (eikonal.harness.jobs.jobs:job-registry-get registry id caller))

(defmethod job-registry-read
    ((registry eikonal.harness.jobs.jobs:job-registry) id &optional caller)
  (eikonal.harness.jobs.jobs:job-registry-read registry id caller))

(defmethod job-registry-append-output
    ((registry eikonal.harness.jobs.jobs:job-registry) id text
     &key channel gap-before)
  (eikonal.harness.jobs.jobs:job-registry-append-output
   registry id text :channel channel :gap-before gap-before))

(defmethod job-registry-peek-output
    ((registry eikonal.harness.jobs.jobs:job-registry) id &optional caller)
  (eikonal.harness.jobs.jobs:job-registry-peek-output registry id caller))

(defmethod job-registry-claim-peeked-output
    ((registry eikonal.harness.jobs.jobs:job-registry) id &optional caller)
  (eikonal.harness.jobs.jobs:job-registry-claim-peeked-output registry id caller))

(defmethod job-registry-read-output
    ((registry eikonal.harness.jobs.jobs:job-registry) id &optional (from 0))
  (eikonal.harness.jobs.jobs:job-registry-read-output registry id from))

(defmethod job-registry-kill
    ((registry eikonal.harness.jobs.jobs:job-registry) id &optional caller reason)
  (eikonal.harness.jobs.jobs:job-registry-kill registry id caller reason))

(defmethod job-registry-wait
    ((registry eikonal.harness.jobs.jobs:job-registry) id timeout-ms
     &optional caller signal)
  (eikonal.harness.jobs.jobs:job-registry-wait registry id timeout-ms caller signal))

(defmethod job-registry-on-job-done
    ((registry eikonal.harness.jobs.jobs:job-registry) ctx listener)
  (eikonal.harness.jobs.jobs:job-registry-on-job-done registry ctx listener))

(defmethod job-registry-on-jobs-changed
    ((registry eikonal.harness.jobs.jobs:job-registry) ctx listener)
  (eikonal.harness.jobs.jobs:job-registry-on-jobs-changed registry ctx listener))

(defmethod job-registry-attach-controller
    ((registry eikonal.harness.jobs.jobs:job-registry) ctx name)
  (eikonal.harness.jobs.jobs:job-registry-attach-controller registry ctx name))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, native provider -> legacy consumer
;;; ---------------------------------------------------------------------------
;;; The other direction, so a legacy caller that still reaches the seam through
;;; its own package sees a native registry the way it saw a legacy one: the boot
;;; tree's hosted rules read the service through +JOBS-SERVICE-NAME+, and a
;;; consumer that has not switched its imports calls the legacy generic.  The
;;; plain functions RUNNING-JOBS and JOB-ACTIVITY-ITEMS need no bridge of their
;;; own: they call the listing generic, which dispatches through the methods
;;; below.

(defmethod eikonal.harness.jobs.jobs:job-registry-start ((registry job-registry) spec)
  (job-registry-start registry spec))

(defmethod eikonal.harness.jobs.jobs:job-registry-update-progress
    ((registry job-registry) id line)
  (job-registry-update-progress registry id line))

(defmethod eikonal.harness.jobs.jobs:job-registry-list
    ((registry job-registry) &optional caller)
  (job-registry-list registry caller))

(defmethod eikonal.harness.jobs.jobs:job-registry-get
    ((registry job-registry) id &optional caller)
  (job-registry-get registry id caller))

(defmethod eikonal.harness.jobs.jobs:job-registry-read
    ((registry job-registry) id &optional caller)
  (job-registry-read registry id caller))

(defmethod eikonal.harness.jobs.jobs:job-registry-append-output
    ((registry job-registry) id text &key channel gap-before)
  (job-registry-append-output registry id text
                              :channel channel :gap-before gap-before))

(defmethod eikonal.harness.jobs.jobs:job-registry-peek-output
    ((registry job-registry) id &optional caller)
  (job-registry-peek-output registry id caller))

(defmethod eikonal.harness.jobs.jobs:job-registry-claim-peeked-output
    ((registry job-registry) id &optional caller)
  (job-registry-claim-peeked-output registry id caller))

(defmethod eikonal.harness.jobs.jobs:job-registry-read-output
    ((registry job-registry) id &optional (from 0))
  (job-registry-read-output registry id from))

(defmethod eikonal.harness.jobs.jobs:job-registry-kill
    ((registry job-registry) id &optional caller reason)
  (job-registry-kill registry id caller reason))

(defmethod eikonal.harness.jobs.jobs:job-registry-wait
    ((registry job-registry) id timeout-ms &optional caller signal)
  (job-registry-wait registry id timeout-ms caller signal))

(defmethod eikonal.harness.jobs.jobs:job-registry-on-job-done
    ((registry job-registry) ctx listener)
  (job-registry-on-job-done registry ctx listener))

(defmethod eikonal.harness.jobs.jobs:job-registry-on-jobs-changed
    ((registry job-registry) ctx listener)
  (job-registry-on-jobs-changed registry ctx listener))

(defmethod eikonal.harness.jobs.jobs:job-registry-attach-controller
    ((registry job-registry) ctx name)
  (job-registry-attach-controller registry ctx name))
