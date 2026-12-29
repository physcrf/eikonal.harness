;;;; index.lisp --- the live agent registry and the process-local initiator scope
;;;;
;;;; Port of packages/core/agent/src/index.ts.
;;;;
;;;; Agent service (`ctx.agents'): it tracks live agents and carries the
;;;; initiating Agent through one driver chain.  Agent CREATION is provided by
;;;; whichever plugin implements AGENT-FACTORY (`dsh-agent-loop'), registered
;;;; through SET-FACTORY; the registry owns identity, publication ordering, and
;;;; teardown, and nothing about how an agent is built or driven.
;;;;
;;;; Initiator methods provide same-process causal attribution only.  Ambient
;;;; presence is neither liveness proof nor authorization; subjects and owners
;;;; remain explicit, as does identity at worker, process, persistence, and wire
;;;; boundaries.
;;;;
;;;; The plugin tail is a native service
;;;;   upstream's `defservice' becomes AGENT-REGISTRY, a plain DEFINE-SERVICE class
;;;;   that does NOT inherit the framework service: the composition provides the instance
;;;;   under the consumer-visible key, and a framework service would be activated
;;;;   a second time by that provide.  The registration context, the projection
;;;;   registry, and the `internal/status' listener capability are constructor
;;;;   arguments; no body resolves a service through a context lookup.
;;;;   ACTIVATE registers the turn-boundary unit and the initiator lifecycle,
;;;;   keeping every disposer, and DEACTIVATE runs them in reverse.
;;;;
;;;; The registry's aggregate
;;;;   The class's slots (%STORE, %ORDER, %FACTORY, %TURN-BOUNDARY-HANDLE,
;;;;   %INITIATOR-STATE) are the state the plain functions read, with the entry
;;;;   structure and the initiator's dynamic variable beside them.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The initiator scope is a dynamic variable, not an async store
;;;;     Upstream keeps two `AsyncLocalStorage' instances because a JavaScript
;;;;     driver chain crosses `await' points.  A Common Lisp boundary cannot
;;;;     outlive its call, so what survives is a dynamically bound association
;;;;     from registry to initiator, which also keeps two registries in one image
;;;;     independent.
;;;;   The initiator lifecycle state survives in full
;;;;     `:ACTIVE', `:CLOSING', and `:DISPOSED' are kept, and so are the two
;;;;     steps: closing refuses new boundaries while reads still answer, and
;;;;     disposal refuses both.
;;;;   Entry points that register take the caller's context
;;;;     There is no traceable proxy here, so the context is an explicit argument
;;;;     — the convention EIKONAL.HARNESS.CORE.SESSION and
;;;;     EIKONAL.HARNESS.NATIVE.SYSTEM-PROMPT follow.
;;;;   No traced-service canonicalization
;;;;     A Common Lisp service is its own object, so the factory is called
;;;;     directly and the slot holds it unwrapped.
;;;;   The typert block is not ported
;;;;     Two lookup tables and their declaration-merge companions existed to put
;;;;     an Agent on a Remote boundary; `dsh-typert-protocol' is recorded as not
;;;;     ported and has no consumer here.

(in-package #:eikonal.harness.native.agent)

;;; ---------------------------------------------------------------------------
;;; The service name
;;; ---------------------------------------------------------------------------

(defconstant +agents-service-name+ 'agents
  "The name the registry registers under, as a context key.

See EIKONAL.HARNESS.CORE.SESSION's +SESSIONS-SERVICE-NAME+ for why this is a symbol rather
than the original's string: a context resolves a service by whatever key it was
provided under, and EQUAL keeps a symbol and a string apart, so the name is one
exported symbol every consumer imports rather than one string each spells.")

;;; ---------------------------------------------------------------------------
;;; The creation factory
;;; ---------------------------------------------------------------------------

(defclass agent-factory ()
  ()
  (:documentation
   "The agent-creation seam a driver implements and registers with SET-FACTORY.

Kept on this package's interface so a consumer can program against `ctx.agents'
without depending on the concrete loop package.  The registry passes the CALLER's
context as OWNER-CTX, and an implementation attaches the unpublished transaction
and the resulting lifecycle to that owner: it must not infer ownership from the
factory object's own registration context.

OPTIONS is a plist.  CREATE takes `:session-id', `:parent-agent', `:meta',
`:inherited-event-count', `:seed', `:agent-options', `:signal', and `:setup';
RESUME takes `:resume-session-id', `:parent-agent', `:agent-options', `:signal',
and `:setup'.  The answer is an agent handle: `(:agent AGENT :dispose THUNK)'."))

(defgeneric agent-factory-create-agent (factory owner-ctx options)
  (:documentation
   "Create a new agent on the caller-supplied session id in OPTIONS.

The implementation builds the session and the agent, runs the unpublished setup,
inserts and announces both, and answers the owned handle.")
  (:method ((factory agent-factory) owner-ctx options)
    (declare (ignore owner-ctx options))
    (%unimplemented factory 'agent-factory-create-agent)))

(defgeneric agent-factory-resume (factory owner-ctx options)
  (:documentation
   "Load a persisted session and resume an agent on it.

The implementation opens the persisted session for write, reads and repairs the
log, publishes it, and answers the owned handle.")
  (:method ((factory agent-factory) owner-ctx options)
    (declare (ignore owner-ctx options))
    (%unimplemented factory 'agent-factory-resume)))

;;; ---------------------------------------------------------------------------
;;; The registry's aggregate state
;;; ---------------------------------------------------------------------------

(defstruct (agent-entry (:constructor %make-agent-entry (id agent owner carrier)))
  "All mutable lifecycle state for one exact registry entry.

OWNER is the runtime creator agent, which is independent of durable session
lineage.  ANNOUNCED and ANNOUNCING track the creation edge; DETACH-REQUESTED
defers a detach asked for by a creation listener until that dispatch unwinds."
  (id nil)
  (agent nil)
  (owner nil)
  (carrier nil)
  (announced nil)
  (announcing nil)
  (detach-requested nil))

(defvar *initiator-scope* '()
  "The initiator each live boundary established, as a (REGISTRY . AGENT) alist.

Dynamically bound, so a boundary's extent is its call's extent — see the file
header for why the original's asynchronous store has no counterpart.  An entry
whose agent is NIL is an explicit clearing boundary, which reads the same as no
entry at all: the answer is the inherited agent, and clearing means there is none.")

;;; ---------------------------------------------------------------------------
;;; The live registry
;;; ---------------------------------------------------------------------------

(define-service agent-registry
    (:requires
     (list eikonal.harness.native.session-projection:+session-projections-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "Live agents, their publication lifecycle, the initiating Agent, and the
turn and step boundaries they publish.

An entry is keyed by the shared agent and session id, and only one exact entry can
publish an id at a time: concurrent create operations may both prepare, but the
second insertion is refused.

The registry owns the `turnBoundary' unit, registered on its own fiber and read
through AGENT-REGISTRY-TURN-BOUNDARY-OF.  Upstream moved it here from the agent
loop in 0.2.1-rc.3: the fold is state a consumer asks the owning service for, not
a registry key it reads behind the owner's back.

CONTEXT is the registration context that owns the projection unit and the
`internal/status' subscription; PROJECTIONS is the session-projection registry the
turn-boundary unit is registered with (NIL when the composition mounts none); ON
is the host listener capability the `internal/status' subscription is installed
through.

The initiator scope is process-local and single-threaded.  It answers causal
attribution for the driver chain a call runs in, and it is neither a liveness
proof nor an authorization: a subject or owner is always stated explicitly.")
  ;; The percent-marked accessors are the aggregate the plain functions read.
  ((store :initform (make-hash-table :test #'equal) :accessor %store)
   (order :initform '() :accessor %order)
   (store-lock :initform (eikonal.harness.threads:make-recursive-lock
                          :name "agent registry")
               :reader %store-lock)
   (factory :initform nil :accessor %factory)
   (turn-boundary-handle :initform nil :accessor %turn-boundary-handle)
   (initiator-state :initform :active :accessor %initiator-state)
   (context :initarg :context
            :initarg :ctx
            :reader agent-registry-service-context)
   (projections :initarg :projections
                :initform nil
                :reader agent-registry-service-projections)
   (on :initarg :on
       :initform nil
       :reader agent-registry-service-on)))

(defmethod initialize-instance :after ((registry agent-registry)
                                       &key &allow-other-keys)
  "Refuse a construction without the registration context.

The context owns the projection unit and the `internal/status' subscription; a
service built without one could not be stopped on the fiber that provided it."
  (unless (agent-registry-service-context registry)
    (error "native agent registry requires :CONTEXT as a constructor argument"))
  nil)

(defmacro with-agent-store-lock ((registry) &body body)
  "Hold REGISTRY's store lock while running BODY.

The store and its order list are written by agent runner threads as well as the
creating thread; the lock is released around every listener dispatch so no user
code runs under it."
  `(eikonal.harness.threads:with-recursive-lock ((%store-lock ,registry))
     ,@body))

(defmethod activate ((registry agent-registry))
  "Register the turn-boundary unit and the initiator lifecycle.

Every registration's disposer is kept the moment it lands.  The lifecycle pair is
registered last so DEACTIVATE's reverse order closes the scope before disposing
it — the order the original's generator yields express.  A failed registration
runs DEACTIVATE, so a partial start leaves no unit behind."
  (setf (%turn-boundary-handle registry) nil
        (%initiator-state registry) :active)
  (labels ((keep (dispose)
             (service-add-disposer registry dispose)))
      (handler-case
          (progn
            (let ((projections (agent-registry-service-projections registry)))
              (when projections
                (let ((handle
                        (session-projection-registry-register
                         projections
                         (agent-registry-service-context registry)
                         +turn-boundary-projection-definition+)))
                  (setf (%turn-boundary-handle registry) handle)
                  (keep (lambda () (projection-handle-dispose handle))))))
            (let ((on (agent-registry-service-on registry)))
              (when on
                (keep (funcall on 'internal/status
                               (lambda (fiber &rest ignored)
                                 (declare (ignore ignored))
                                 (%maybe-close-initiators registry fiber))))))
            (keep (lambda () (%dispose-initiators registry)))
            (keep (lambda () (%close-initiators registry)))
            registry)
        (error (condition)
          (deactivate registry)
          (error condition)))))

(defmethod deactivate ((registry agent-registry))
  "Run every registration's disposer, in reverse registration order.

A failed ACTIVATE calls this too, so every step is safe after a partial start: an
empty disposer list is a no-op and a released handle is already disposed.  The
turn-boundary handle itself is retained: a caller holding it reads released state
rather than `unregistered', which is why the registry keeps a handle instead of a
disposer."
  (call-next-method)
  (setf (%initiator-state registry) :disposed)
  (values))

(defun agent-registry-turn-boundary-of (registry session)
  "Read SESSION's turn and step boundary through REGISTRY's unit.

Answers the fold state: the open turn (or NIL), the last step, and the last turn.
A session the unit has not seen yet folds the whole log on first read, so a
resumed session answers the boundary its committed events describe.  The handle
stays readable after the registry's fiber unloads; a caller holding it reads
released state rather than `unregistered', which is the reason the registry keeps
a handle instead of a disposer."
  (let ((handle (%turn-boundary-handle registry)))
    (and handle (projection-handle-state-of handle session))))

;;; ---------------------------------------------------------------------------
;;; The initiator scope
;;; ---------------------------------------------------------------------------

(defun %close-initiators (registry)
  "Reject new initiator boundaries while reads still answer."
  (when (eq (%initiator-state registry) :active)
    (setf (%initiator-state registry) :closing))
  nil)

(defun %dispose-initiators (registry)
  "Invalidate every retained reference to the initiator scope."
  (%close-initiators registry)
  (setf (%initiator-state registry) :disposed)
  nil)

(defun %maybe-close-initiators (registry fiber)
  "Close the scope when FIBER is unloading and owns this registry's lifecycle."
  (when (and (eq (fiber-state fiber) :unloading)
             (%has-lifecycle-ancestor-p registry fiber))
    (%close-initiators registry))
  nil)

(defun %has-lifecycle-ancestor-p (registry candidate)
  "Whether one unloading fiber owns this registry's lifecycle.

Walks up from the registry's context's fiber; the root's parent is itself, which
is where the walk stops."
  (let ((fiber (context-fiber (service-ctx registry))))
    (loop
      (when (eq fiber candidate) (return t))
      (let* ((parent-ctx (fiber-parent fiber))
             (parent (and parent-ctx (context-fiber parent-ctx))))
        (when (or (null parent) (eq parent fiber)) (return nil))
        (setf fiber parent)))))

(defun agent-registry-current-initiator (registry)
  "Read the Agent that initiated the inherited driver chain, or NIL.

Use this optional form for logging, tracing, metrics, or host attribution that
also supports agentless calls.  When a parent creates a child, setup reports the
causal parent while the setup callback's Agent parameter identifies the child.

Signals once this registry's initiator scope is disposed."
  (when (eq (%initiator-state registry) :disposed)
    (error 'initiator-scope-disposed-error))
  (cdr (assoc registry *initiator-scope* :test #'eq)))

(defun agent-registry-require-initiator (registry)
  "Read the initiating Agent and fail when no initiator boundary is active.

Use this for private helpers contractually below a driver, or for a
deployment-owned outbound request whose contract forbids agentless calls.
Generic or direct-call paths use optional lookup or explicit request fields.

Signals when no initiator is active or this registry's scope is disposed."
  (let ((agent (agent-registry-current-initiator registry)))
    (unless agent (error 'no-initiator-error))
    agent))

(defun agent-registry-with-initiator (registry agent operation)
  "Run OPERATION with AGENT as the inherited initiator for its extent.

Presence is neither liveness proof nor authorization: this establishes attribution
only.  A queue or wire receiver may establish this boundary after validating
explicit identity and resolving the exact live Agent; this function does neither.

Signals when the initiator scope is closing or disposed, and whatever OPERATION
signals — the binding unwinds either way."
  (%assert-initiators-active registry)
  (let ((*initiator-scope* (acons registry agent *initiator-scope*)))
    (funcall operation)))

(defun agent-registry-without-initiator (registry operation)
  "Run OPERATION inside a boundary that hides any inherited initiator.

Use this while creating lazy shared timers, queue pumps, pool maintenance,
watchers, or exporters so they do not inherit the first Agent that happens to
initialize them.  It clears only initiator attribution, not explicit fields.

Signals when the initiator scope is closing or disposed, and whatever OPERATION
signals."
  (%assert-initiators-active registry)
  (let ((*initiator-scope* (acons registry nil *initiator-scope*)))
    (funcall operation)))

(defun %assert-initiators-active (registry)
  "Refuse a new initiator boundary unless the scope is still active."
  (unless (eq (%initiator-state registry) :active)
    (error 'initiator-scope-disposed-error)))

;;; ---------------------------------------------------------------------------
;;; The factory slot
;;; ---------------------------------------------------------------------------

(defun agent-registry-set-factory (registry ctx factory)
  "Register FACTORY on CTX's fiber and answer the effect disposer.

The effect belongs to CTX, so unloading the plugin that registered a factory
clears the slot with it.  Signals when a factory is already registered.

The answer is the exact effect disposer, and its identity is load-bearing: a
composite (generator) effect that owns a teardown ORDER can yield it so the
clearing nests at that position."
  (context-effect
   ctx
   (lambda ()
     (when (%factory registry)
       (error 'factory-already-registered-error))
     (setf (%factory registry) factory)
     (lambda () (setf (%factory registry) nil)))
   "agents.setFactory()"))

(defun %require-factory (registry)
  "The registered factory, or a refusal naming what to load."
  (or (%factory registry)
      (error 'no-agent-factory-error)))

(defun agent-registry-create (registry ctx options)
  "Create and publish a new agent through the registered factory.

CTX is the caller's context, which owns the transaction and the live handle the
factory answers; OPTIONS is what AGENT-FACTORY-CREATE-AGENT takes.  Signals when
no factory is registered, and whatever creation or setup signals."
  (agent-factory-create-agent (%require-factory registry) ctx options))

(defun agent-registry-resume (registry ctx options)
  "Load a persisted session and resume an agent on it through the registered factory.

CTX is the caller's context and OPTIONS is what AGENT-FACTORY-RESUME takes.
Signals when no factory is registered, and whatever the load or setup signals."
  (agent-factory-resume (%require-factory registry) ctx options))

;;; ---------------------------------------------------------------------------
;;; Publication
;;; ---------------------------------------------------------------------------

(defun agent-registry-register (registry ctx agent)
  "Register a live AGENT with source `startup', as an effect on CTX's fiber.

Signals when the id is already registered, when the agent's identity disagrees
with its session's, or when a `agent/created' listener fails — a listener failure
rolls the entry back and is re-signalled, which is the pairing the caller holds.
Answers the awaitable effect disposer; disposing it, or unloading CTX's fiber,
unregisters the agent and emits `agent/disposed'."
  (context-effect
   ctx
   (lambda ()
     (let ((detach (agent-registry-enter registry agent nil)))
       ;; Written out rather than left to the effect machinery: an effect drains
       ;; only what a NORMAL return hands back, so a throwing announcement would
       ;; otherwise leak the entry it had just inserted.
       (handler-case
           (progn (agent-registry-announce registry agent :startup) detach)
         (error (condition)
           (funcall detach)
           (error condition)))))
   "agents.register()"))

(defun agent-registry-enter (registry agent owner)
  "Insert an already-constructed AGENT without announcing it, and answer its detach.

OWNER is the explicitly supplied live runtime owner, or NIL for a top-level
runtime root; it is runtime ownership, not the resumed session's durable parent
lineage.  This is the advanced ordered-lifecycle primitive a factory uses: it
completes setup while the agent is unpublished, assigns the detach into its
composite teardown, and then calls ANNOUNCE.  Ordinary callers use REGISTER.

The answer is an idempotent closure that removes this exact entry and emits
`agent/disposed' with listener failures contained.  Called from a `agent/created'
listener, removal and disposal wait until that dispatch settles."
  (let ((id (agent-id agent)))
    (unless (equal id (session-id (agent-session agent)))
      (error 'agent-id-mismatch-error
             :actual id :expected (session-id (agent-session agent))))
    (let* ((carrier (agent-carrier (service-ctx registry) agent))
           (entry nil)
           (entered t))
      (with-agent-store-lock (registry)
        ;; The authoritative collision boundary: concurrent create operations may
        ;; both prepare, but only one exact entry can publish.  The check and the
        ;; insertion are one critical section.
        (when (gethash id (%store registry))
          (error 'agent-already-registered-error :id id))
        (setf entry (%make-agent-entry id agent owner carrier))
        (setf (gethash id (%store registry)) entry)
        (setf (%order registry) (append (%order registry) (list id))))
      (lambda ()
        (let ((first nil))
          (with-agent-store-lock (registry)
            (when entered
              (setf entered nil
                    first t)))
          (when first
            ;; Every callback reached by this creation dispatch must observe the
            ;; same live entry, and disposal must follow creation: a listener may
            ;; own the advanced detach capability, so both are deferred until the
            ;; announcement's dispatch has settled.
            (let ((detach nil))
              (with-agent-store-lock (registry)
                (if (agent-entry-announcing entry)
                    (setf (agent-entry-detach-requested entry) t)
                    (setf detach t)))
              (when detach
                (%detach-entered registry entry)))))))))

(defun %detach-entered (registry entry)
  "Remove one exact entered agent and emit its paired disposal when announced."
  (let ((announced nil))
    (with-agent-store-lock (registry)
      (setf (agent-entry-detach-requested entry) nil)
      ;; A stale capability can never delete a later same-id lifecycle: the
      ;; captured entry identity is the final boundary.
      (unless (eq (gethash (agent-entry-id entry) (%store registry)) entry)
        (return-from %detach-entered nil))
      (remhash (agent-entry-id entry) (%store registry))
      (setf (%order registry) (remove (agent-entry-id entry) (%order registry)
                                     :test #'equal))
      (setf announced (agent-entry-announced entry)))
    ;; An insertion rolled back before the announcement was never externally
    ;; created, so emitting disposed would invent an impossible lifecycle edge.
    (when announced
      (%emit-disposed entry)))
  nil)

(defun %emit-disposed (entry)
  "Emit the paired disposal edge through the entry's stable carrier.

Every listener runs and a throw is logged and contained, so a broken observer
cannot make a teardown look failed nor starve a later one."
  (let* ((carrier (agent-entry-carrier entry))
         (payload (list :agent (agent-entry-agent entry)))
         (callbacks (events-dispatch (context-events carrier)
                                     :emit 'agent/disposed
                                     (list payload) carrier)))
    (dolist (callback callbacks)
      (handler-case (funcall callback payload)
        (error (condition)
          (logger-warn
           (context-logger carrier) "~a"
           (format nil "agent \"~a\": agent/disposed listener threw: ~a"
                   (agent-entry-id entry)
                   (princ-to-string condition))))))
    nil))

(defun agent-registry-announce (registry agent source &optional signal)
  "Announce an agent previously inserted with ENTER.

SOURCE is `:STARTUP', `:RESUME', `:CLEAR', or `:COMPACT', and SIGNAL is the
optional factory initialization cancellation signal passed to listeners.  The
listeners are dispatched serially through the entry's carrier and a failure
propagates, which is what fails the creation.

Signals when AGENT is not the exact live entry for its id, or its announcement
already began — including a reentrant call from a creation listener."
  (let ((entry nil))
    (with-agent-store-lock (registry)
      (setf entry (gethash (agent-id agent) (%store registry)))
      (unless (and entry (eq (agent-entry-agent entry) agent))
        (error 'agent-not-live-error :id (agent-id agent)))
      (when (or (agent-entry-announced entry) (agent-entry-announcing entry))
        (error 'agent-already-announced-error :id (agent-entry-id entry)))
      ;; Marked before the dispatch so a listener cannot recursively create a
      ;; second lifecycle edge; a detach still pairs a partially delivered first
      ;; edge, because the announcement's :finally runs on a listener failure too.
      (setf (agent-entry-announcing entry) t
            (agent-entry-announced entry) t))
    (unwind-protect
         (context-serial (agent-entry-carrier entry)
                         'agent/created
                         (list* :agent (agent-entry-agent entry)
                                :source source
                                (when signal (list :signal signal))))
      (let ((detach nil))
        (with-agent-store-lock (registry)
          (setf (agent-entry-announcing entry) nil)
          (when (agent-entry-detach-requested entry)
            (setf detach t)))
        (when detach
          (%detach-entered registry entry)))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Reading the registry
;;; ---------------------------------------------------------------------------

(defun %entries-in-order (registry)
  "The live entries of REGISTRY, in registration order.

The original's `Map' promises insertion order and three things depend on it: the
order LIST and ROOTS answer in.  A hash table has no order, so the key list is
kept beside it."
  (with-agent-store-lock (registry)
    (loop for id in (%order registry)
          for entry = (gethash id (%store registry))
          when entry collect entry)))

(defun agent-registry-get (registry id)
  "The live agent named ID, or NIL when no live agent has that id."
  (let ((entry (with-agent-store-lock (registry)
                 (gethash id (%store registry)))))
    (and entry (agent-entry-agent entry))))

(defun agent-registry-is-owned-by (registry id owner)
  "Whether the live agent named ID was created through OWNER's scoped context.

Runtime ownership is independent of durable session lineage and remains
unambiguous when unrelated providers reuse an id.  Answers T only while the exact
entry is live under that owner."
  (let ((entry (with-agent-store-lock (registry)
                 (gethash id (%store registry)))))
    (and entry (eq (agent-entry-owner entry) owner) t)))

(defun agent-registry-list (registry)
  "All live agents, in registration order, as a fresh list.

Mutating the answer does not affect the registry."
  (mapcar #'agent-entry-agent (%entries-in-order registry)))

(defun agent-registry-roots (registry)
  "All live top-level agents, in registration order.

A top-level agent was created without an owning agent context; durable session
lineage does not affect this runtime relation, so a resumed fork may still be a
root."
  (loop for entry in (%entries-in-order registry)
        unless (agent-entry-owner entry)
          collect (agent-entry-agent entry)))

;;; ---------------------------------------------------------------------------
;;; Framework accessors and the loadable plugin
;;; ---------------------------------------------------------------------------
;;; The registry is a plain DEFINE-SERVICE class rather than a framework service,
;;; so the composition constructs it with explicit constructor arguments.  A
;;; composition that loads the row by plugin name (`agent-registry', as the
;;; minimal tree and the test harnesses do) reaches the `agent-registry' plugin
;;; below, which builds the same instance from the surrounding context.

(defmethod service-ctx ((registry agent-registry))
  "The registration context, so a framework-shaped read keeps its effect on the tree.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot."
  (agent-registry-service-context registry))

(defmethod service-config ((registry agent-registry))
  "The service's configuration, which the registry does not take.

The source service had none; answering NIL keeps a framework-shaped read's answer."
  (declare (ignore registry))
  nil)

(defun mount-agent-registry (ctx &key (projections nil projections-p))
  "Build, activate, and provide the native registry over CTX.

CTX is the registration context.  PROJECTIONS defaults to the session-projection
registry CTX already provides; a composition that states NIL keeps a registry
without the turn-boundary unit.  The mount is owned by CTX's fiber: disposing it
deactivates the registry and withdraws the provision, which is the lifetime the
`agent-registry' row had.

This is the function form the test fixtures call; a production tree mounts the
registry through its hosted rule and the host loader's effect frame."
  (let* ((projections
           (if projections-p
               projections
               (host:context-service ctx +session-projections-service-name+ :errorp nil)))
         (registry (make-agent-registry
                    :context ctx
                    :projections projections
                    :on (lambda (name handler)
                          (host:context-on ctx name handler)))))
    (host:context-effect
     ctx (lambda ()
           (activate registry)
           (list (lambda () (deactivate registry))))
     "agents.registry()")
    (host:context-provide ctx +agents-service-name+ registry)
    registry))
