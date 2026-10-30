;;;; service.lisp --- the registry's definition table and revision lifecycle
;;;;
;;;; Port of the `AgentPresetRegistry' parts of
;;;; packages/preset/agent-preset-registry/src/index.ts this port can own today:
;;;; registering a declaration, activating its composition under an owned scope,
;;;; retiring a revision once its users leave, answering the roster and the
;;;; composition inventory, and committing a blank-session selection.
;;;;
;;;; The agent-facing binding (`mount'/`recompose'/`composeFrom'/`select''s
;;;; recorded revision) needs the scope-parent binding of a live Agent context and
;;;; lands with the Agent integration; `SELECT' here owns the commit itself.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Registrations are plists in an EQUAL table
;;;;     A definition is `(:config CONFIG [:context CTX] [:scope SCOPE]
;;;;     [:generation GEN] [:broken STRING])'; the table maps id to it, which is
;;;;     what the original's `Map<string, Definition>' holds.
;;;;   Activation is synchronous
;;;;     `register' activates immediately and records a mount failure as `broken'
;;;;     instead of awaiting an activation promise; a caller reads `broken' the
;;;;     same way the original's roster does.
;;;;   `select' takes the boundary state
;;;;     The lock reads the `turnBoundary' projection in the original; here the
;;;;     caller passes that state (or NIL) so the service stays readable without
;;;;     a projection registry.

(in-package #:eikonal.harness.preset.agent-preset-registry)

(defstruct (generation (:constructor %make-generation (scope key mount)))
  "One retained composition revision.

SCOPE owns the mount's registrations, KEY the opaque scope identity bindings point
at, MOUNT the live preset mount, USERS how many Agent bindings retain it, and
RETIRED whether its declaration has unregistered."
  (scope nil)
  (key nil :read-only t)
  (mount nil :read-only t)
  (users 0)
  (retired nil))

(defclass agent-preset-registry ()
  ((owner :initarg :owner :initform nil :reader agent-preset-registry-owner)
   (policy :initarg :policy :initform nil :accessor agent-preset-registry-policy)
   (definitions :initform (make-hash-table :test #'equal)
                :reader agent-preset-registry-definitions)
   (bindings :initform (make-hash-table :test #'equal)
             :reader agent-preset-registry-bindings)
   (generations :initform (make-hash-table :test #'equal)
                :reader agent-preset-registry-generations)
   (projection-handle :initform nil :accessor agent-preset-registry-projection-handle))
  (:documentation
   "The registry of YAML-declared presets and the revisions Agents retain.

OWNER is the context definitions are activated under (NIL when this registry is
read-only), POLICY the selection policy, and DEFINITIONS an EQUAL table of id to
definition record.  BINDINGS maps an Agent scope key to the revision it joined,
and GENERATIONS maps a revision scope key to that revision.

A class rather than a structure so the `agentPresets' Cordis service below can be
this very registry: the composition seam dispatching on `agent-preset-registry'
then also matches the mounted service."))

(defun agent-preset-registry-p (value)
  "Whether VALUE is a preset registry."
  (typep value 'agent-preset-registry))

(defun make-agent-preset-registry (owner policy)
  "A registry over OWNER, with POLICY as its selection policy.

OWNER is the context definitions activate under; NIL makes the registry readable
but not mountable, which is how a cold reader opens one.  When OWNER can reach the
`session-projections' service, the `agentPreset' projection is registered there,
so a resumed or forked session reconstructs the preset it actually ran."
  (let ((registry (make-instance 'agent-preset-registry :owner owner :policy policy)))
    (when owner
      (let ((projections (ignore-errors
                           (cordis:context-get owner
                                               eikonal.harness.session.session-projection:+session-projections-service-name+))))
        (when projections
          (setf (agent-preset-registry-projection-handle registry)
                (eikonal.harness.session.session-projection:session-projection-registry-register
                 projections owner (agent-preset-projection-definition))))))
    registry))

;;; ---------------------------------------------------------------------------
;;; The Cordis service
;;; ---------------------------------------------------------------------------

(defparameter +agent-preset-registry-config-schema+
  (schemastery:schema-object
   (list :default (schemastery:schema-required
                   (schemastery:schema-min (schemastery:schema-string) 1))
         :selected-default (schemastery:schema-string)))
  "The registry service's own configuration: the deployment default and the user's.

`selectedDefault' is the user's choice and outranks `default'; the policy record
the registry answers with keeps the two apart instead of collapsing them at load
time.")

(cordis:defservice agent-presets-service (agent-preset-registry cordis:service)
    ()
  :provide +agent-presets-service-name+
  :config +agent-preset-registry-config-schema+
  :documentation
  "Registry of YAML-declared presets, registered as the `agentPresets' service.

The service IS the registry: the composition seam dispatch on `agent-preset-registry'
is therefore also the service's own class, and a caller that obtains the service
from a context can pass it straight to the registry readers."
  )

(defmethod initialize-instance :after ((service agent-presets-service)
                                       &key &allow-other-keys)
  "Give the service its owner and policy, then register the projection.

The owner is the context the service was mounted on, which is where definitions
activate.  Registration of `agentPreset' happens here rather than in a plugin so
every construction path — a mounted service and a cold reader alike — agrees."
  (let ((ctx (cordis:service-ctx service))
        (config (cordis:service-config service)))
    (setf (slot-value service 'owner) ctx
          (slot-value service 'policy)
          (make-agent-preset-policy :default (getf config :default)
                                    :selected-default (getf config :selected-default)))
    (when ctx
      (let ((projections (ignore-errors
                           (cordis:context-get
                            (cordis:context-root ctx)
                            eikonal.harness.session.session-projection:+session-projections-service-name+
                            :strict nil))))
        (when projections
          (setf (agent-preset-registry-projection-handle service)
                (eikonal.harness.session.session-projection:session-projection-registry-register
                 projections ctx (agent-preset-projection-definition)))))
      ;; A committed selection is announced on the hosting context, which is what
      ;; a client watching the roster listens to.  The request is the service's own
      ;; subscription, so it lives and dies with the service's fiber.
      (cordis:context-on
       ctx 'session/event
       (lambda (session event)
         (when (eq (eikonal.harness.core.session:event-type event) +agent-preset-selected-event+)
           (cordis:context-emit ctx 'agent-preset/selected
                                (eikonal.harness.core.session:session-id session)
                                (getf (eikonal.harness.core.session:event-data event) :agent-preset)))
         nil))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Definition records
;;; ---------------------------------------------------------------------------

(defstruct (agent-preset-definition (:constructor %make-agent-preset-definition (config context)))
  "One registered declaration and the revision its activation retains.

CONFIG is the parsed preset definition, CONTEXT the scope root it mounts under,
SCOPE and GENERATION the activated revision (both NIL while broken or unactivated),
and BROKEN the mount diagnostic when activation failed."
  (config nil :read-only t)
  (context nil :read-only t)
  (scope nil)
  (generation nil)
  (broken nil))

(defun agent-preset-registry-definition (registry id)
  "The registered definition for ID, or NIL."
  (gethash id (agent-preset-registry-definitions registry)))

(defun agent-preset-definition-list (registry)
  "Every registered definition, in registration order."
  (let ((definitions '()))
    (maphash (lambda (id definition)
               (declare (ignore id))
               (push definition definitions))
             (agent-preset-registry-definitions registry))
    (nreverse definitions)))

(defun %definition-plists (registry)
  "The registered definitions as the plists the read helpers take."
  (mapcar (lambda (definition)
            (list :config (agent-preset-definition-config definition)
                  :broken (agent-preset-definition-broken definition)))
          (agent-preset-definition-list registry)))

(defun %register-definition (registry config context)
  "Record CONFIG as a definition, answering the new record."
  (let ((id (getf config :id)))
    (unless (and (stringp id) (plusp (length id)))
      (error "Preset id must not be empty"))
    (when (gethash id (agent-preset-registry-definitions registry))
      (error "Duplicate agent preset: ~a" id))
    (let ((definition (%make-agent-preset-definition config context)))
      (setf (gethash id (agent-preset-registry-definitions registry)) definition)
      definition)))

(defun agent-preset-registry-activate (registry definition)
  "Activate DEFINITION's composition, recording a broken diagnostic on failure.

Activation mints one scope under the registry's owner, mounts the declared rows
into it, and keeps the generation while the definition lives.  A failure leaves
the definition registered and broken, which is what the roster reports."
  (let* ((registry-owner (agent-preset-registry-owner registry))
         (context (or (agent-preset-definition-context definition) registry-owner))
         (config (agent-preset-definition-config definition))
         (id (getf config :id)))
    (cond
      ((null context)
       (setf (agent-preset-definition-broken definition)
             "agent-preset: mounting requires a scope"))
      ((entry-list-problem (getf config :plugins))
       (setf (agent-preset-definition-broken definition)
             (entry-list-problem (getf config :plugins))))
      (t
        (let* ((key (list id))
               (scope (eikonal.harness.core.scope:create-scope context key)))
          (handler-case
              (let* ((mount (mount-preset (eikonal.harness.core.scope:scope-ctx scope) id
                                          (getf config :plugins)))
                   (generation (%make-generation scope key mount)))
                (setf (agent-preset-definition-scope definition) scope
                      (agent-preset-definition-generation definition) generation)
                (setf (gethash key (agent-preset-registry-generations registry))
                      generation)
                nil)
            (error (condition)
              (setf (agent-preset-definition-broken definition) (mount-detail condition))
              (ignore-errors (eikonal.harness.core.scope:scope-dispose scope))
              (agent-preset-definition-broken definition))))))
    definition))

(defun agent-preset-registry-register (registry config &key context)
  "Register and eager-load CONFIG; activation failure remains visible in the roster.

CONFIG is the parsed preset definition; CONTEXT is the context to mount under, or
NIL to use the registry's owner.  Answers an idempotent unregister function."
  (let* ((definition (%register-definition registry config context))
         (id (getf config :id))
         (disposed nil))
    (agent-preset-registry-activate registry definition)
    (lambda ()
      (unless disposed
        (setf disposed t)
        (agent-preset-registry-unregister registry id)))))

(defun agent-preset-registry-unregister (registry id)
  "Remove ID's definition and retire its revision once its users leave."
  (let ((definition (gethash id (agent-preset-registry-definitions registry))))
    (when definition
      (remhash id (agent-preset-registry-definitions registry))
      (let ((generation (agent-preset-definition-generation definition)))
        (when generation
          (setf (generation-retired generation) t)
          (agent-preset-registry-collect registry generation))))
    nil))

(defun agent-preset-registry-collect (registry generation)
  "Dispose GENERATION's scope once it is retired and no binding retains it."
  (when (and (generation-retired generation) (zerop (generation-users generation)))
    (when (generation-scope generation)
      (remhash (generation-key generation) (agent-preset-registry-generations registry))
      (eikonal.harness.core.scope:scope-dispose (generation-scope generation))
      (setf (generation-scope generation) nil))
    nil)
  nil)

;;; ---------------------------------------------------------------------------
;;; Reading the registry
;;; ---------------------------------------------------------------------------

(defun agent-preset-registry-rows (registry)
  "Every declared preset as a public record, sorted by order then identity."
  (agent-preset-rows (%definition-plists registry)))

(defun agent-preset-registry-roster (registry)
  "The selection roster, each row marked when it is the default."
  (agent-preset-roster (%definition-plists registry)
                       (agent-preset-default-id (agent-preset-registry-policy registry))))

(defun agent-preset-registry-resolve (registry &optional id)
  "Resolve one identity without starting an Agent."
  (agent-preset-resolve (%definition-plists registry)
                        (agent-preset-registry-policy registry)
                        id))

(defun agent-preset-registry-document (registry id &optional (dumper #'entry-list-yaml))
  "Read one declaration's child plugin list as YAML, for viewing only."
  (agent-preset-document (%definition-plists registry) id dumper))

(defun %inactive-evaluator (expression)
  "The evaluator a declared-composition read uses: no mount, no answer."
  (declare (ignore expression))
  (error "Inactive definition"))

(defun agent-preset-registry-composition-inventory (registry)
  "Read plugin rows without creating an Agent.

Answers a vector of compositions in declaration order: a mounted revision answers
its live rows, a declaration answers its declared rows (or an empty list when the
declaration itself is broken)."
  (let* ((default-id (agent-preset-default-id (agent-preset-registry-policy registry)))
         (rows (make-array 0 :adjustable t :fill-pointer 0)))
    (dolist (definition (agent-preset-definition-list registry))
      (let* ((config (agent-preset-definition-config definition))
             (generation (agent-preset-definition-generation definition))
             (broken (agent-preset-definition-broken definition))
             (declared (definition-composition (getf config :plugins) #'%inactive-evaluator)))
        (vector-push-extend
         (make-agent-preset-composition
          :id (getf config :id)
          :name (getf config :name)
          :is-default (equal (getf config :id) default-id)
          :broken broken
          :rows (cond (generation (mounted-composition-rows
                                   (preset-mount-tree (generation-mount generation))))
                      ((getf declared :rows) (getf declared :rows))
                      (t (vector))))
         rows)))
    (coerce rows 'vector)))

;;; ---------------------------------------------------------------------------
;;; Agent bindings
;;; ---------------------------------------------------------------------------

(defun %binding-key (ctx)
  "The identity CTX's preset binding is recorded under.

A scoped context is keyed by its scope tag, which is what the original binds.  A
context with no scope — this port's Agent contexts, whose scope the agent factory
does not mint — is keyed by the context object itself, so the same binding record
answers both readers without inventing a scope the rest of the runtime cannot see."
  (or (scope-of ctx) ctx))

(defun agent-preset-registry-generation-for (registry ctx)
  "The retained revision CTX is parented to, or NIL.

The binding table is the authority: a scoped context keys it by scope tag and also
records the ancestor link, an unscoped one by the context itself.  A context with
no binding of its own falls back to its scope ancestry, which is how a descendant
that never joined still reports the revision its chain runs under."
  (let* ((key (%binding-key ctx))
         (binding (gethash key (agent-preset-registry-bindings registry))))
    (if binding
        (cdr binding)
        (let* ((scope (scope-of ctx))
               (parent (and scope (scope-parent-of scope))))
          (and parent (gethash parent (agent-preset-registry-generations registry)))))))

(defun agent-preset-registry-composed-preset (registry ctx)
  "The preset identity a live Agent uses, or NIL."
  (let ((generation (agent-preset-registry-generation-for registry ctx)))
    (and generation (preset-mount-preset-id (generation-mount generation)))))

(defun %bind (registry ctx generation)
  "Parent CTX's scope to GENERATION and count the new user.

Replacing an existing binding rebinds the ancestor and releases the old revision;
a first join creates the binding and registers the cleanup that releases it."
  (let ((key (%binding-key ctx))
        (scope (scope-of ctx)))
    (let ((binding (gethash key (agent-preset-registry-bindings registry))))
      (cond
        ((and binding (eq (cdr binding) generation)) nil)
        (binding
         (when (car binding)
           (funcall (car binding) (generation-key generation)))
         (incf (generation-users generation))
         (let ((old (cdr binding)))
           (setf (cdr binding) generation)
           (decf (generation-users old))
           (agent-preset-registry-collect registry old)))
        (t
         (let ((binding (cons (and scope
                                   (bind-scope-parent scope (generation-key generation)))
                              generation)))
           (incf (generation-users generation))
           (setf (gethash key (agent-preset-registry-bindings registry)) binding)
           (cordis:context-effect
            ctx
            (lambda ()
              (lambda ()
                (remhash key (agent-preset-registry-bindings registry))
                (decf (generation-users generation))
                (agent-preset-registry-collect registry generation)))
            "agent-preset.binding")))))))

(defun agent-preset-registry-bind (registry ctx generation)
  "Bind CTX's scope to GENERATION, answering the preset identity."
  (%bind registry ctx generation)
  (preset-mount-preset-id (generation-mount generation)))

(defun agent-preset-registry-mount (registry ctx &optional id)
  "Bind an unpublished Agent context to the current preset revision.

CTX is an Agent context from its setup callback; ID an explicit preset, or the
default.  Answers the bound preset identity."
  (let ((generation (agent-preset-registry-retain
                     registry (or id (agent-preset-default-id
                                       (agent-preset-registry-policy registry))))))
    (unwind-protect
         (agent-preset-registry-bind registry ctx generation)
      (agent-preset-registry-release registry generation))))

(defun agent-preset-registry-compose-from (registry ctx parent-ctx)
  "Join CTX to the exact revision PARENT-CTX retains.

Answers the inherited preset identity, or NIL in a preset-free composition.
The parent's revision must still be retained; a context that never joined one
and whose parent composed nothing inherits nothing."
  (let ((generation (agent-preset-registry-generation-for registry parent-ctx)))
    (unless generation
      (when (agent-preset-registry-composed-preset registry parent-ctx)
        (error "Parent preset revision is unavailable"))
      (return-from agent-preset-registry-compose-from nil))
    (when (gethash (%binding-key ctx) (agent-preset-registry-bindings registry))
      (error "Child already joined a preset"))
    (%bind registry ctx generation)
    (preset-mount-preset-id (generation-mount generation))))

(defun agent-preset-registry-recompose (registry ctx id)
  "Rebind a blank Agent to ID, answering the bound identity.

The caller owns the blank-session check; a recomposition only changes which
revision this context runs under."
  (agent-preset-registry-mount registry ctx id))

;;; ---------------------------------------------------------------------------
;;; Revision retention
;;; ---------------------------------------------------------------------------

(defun agent-preset-registry-retain (registry id)
  "Retain ID's live revision for one reader, answering its GENERATION.

Signals NOT-FOUND for an unknown identity and INVALID for a definition that
cannot compose a session."
  (let ((definition (gethash id (agent-preset-registry-definitions registry))))
    (unless definition (agent-preset-not-found id (%definition-plists registry)))
    (let ((broken (agent-preset-definition-broken definition))
          (generation (agent-preset-definition-generation definition)))
      (if (or broken (null generation))
          (agent-preset-invalid id (or broken "preset is not active"))
          (progn (incf (generation-users generation))
                 generation)))))

(defun agent-preset-registry-release (registry generation)
  "Release one reader's retention of GENERATION."
  (when (plusp (generation-users generation))
    (decf (generation-users generation)))
  (agent-preset-registry-collect registry generation)
  nil)

;;; ---------------------------------------------------------------------------
;;; Selection
;;; ---------------------------------------------------------------------------

(defun agent-preset-registry-preset-for-session (registry session)
  "The preset id SESSION is recorded as running, or NIL when none is recorded.

Answers the `agentPreset' fold: the header's preset for a session that never
switched, or the last committed selection.  A caller asks the owning service, so it
never has to know the projection key, whether the unit is currently registered, or
which plugin registered it — the retained handle folds on demand.

This is the port's `ctx.agentPresets.presetForSession(session)'."
  (let ((handle (agent-preset-registry-projection-handle registry)))
    (and handle
         (eikonal.harness.session.session-projection:projection-handle-state-of
          handle session))))

(defun selection-locked-p (boundary)
  "Whether a session's turn boundary has left the blank window.

BOUNDARY is the `turnBoundary' projection state.  An open turn, or any completed
turn, fixes the composition; an absent boundary means nothing has started."
  (and boundary
       (or (not (null (getf boundary :open-turn-start-seq)))
           (and (numberp (getf boundary :last-turn))
                (plusp (getf boundary :last-turn))))
       t))

(defun agent-preset-registry-select (registry session id
                                    &key boundary projections ctx)
  "Commit ID as SESSION's preset while it is still blank.

BOUNDARY is the session's `turnBoundary' state; when PROJECTIONS is supplied the
state is read from it instead, which is how the service answers without a caller
threading projection state through.  A started conversation signals
`agent-preset/locked'.

A session that already runs this exact revision — the definition's live revision
is the one CTX is bound to and the durable projection already names ID — is left
alone: nothing is appended and nothing is announced, because the composition did
not change.

The selection is otherwise appended as the log-only `agent-preset/selected'
event so a resume or fork rebuilds the same composition.  Answers the committed
identity."
  (let* ((agents (and ctx (ignore-errors
                            (cordis:context-get ctx +agents-service-name+))))
         (boundary (or boundary
                       (and agents
                            (agent-registry-turn-boundary-of agents session))
                       (and projections
                            (nth-value 0 (eikonal.harness.session.session-projection:session-projection-registry-state-of
                                          projections session "turnBoundary"))))))
    (when (selection-locked-p boundary)
      (error 'agent-preset-error
             :code +agent-preset-locked-code+
             :agent-preset id
             :message "This session has already started"))
    (let ((definition (gethash id (agent-preset-registry-definitions registry))))
      (unless definition
        (agent-preset-not-found id (%definition-plists registry)))
      (let ((broken (agent-preset-definition-broken definition))
            (generation (agent-preset-definition-generation definition)))
        (when (or broken (null generation))
          (agent-preset-invalid id (or broken "preset is not active")))
        (let* ((handle (agent-preset-registry-projection-handle registry))
               (projected (and handle
                               (eikonal.harness.session.session-projection:projection-handle-state-of
                                handle session))))
          (when (and ctx
                     (eq (agent-preset-registry-generation-for registry ctx) generation)
                     (equal projected id))
            (return-from agent-preset-registry-select id)))))
    (eikonal.harness.core.session:session-append session +agent-preset-selected-event+
                                     (list :agent-preset id))
    id))
