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
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice agent-presets-service (agent-preset-registry
;;;;     cordis:service)' becomes AGENT-PRESETS-SERVICE, a plain subclass of the
;;;;     DEFINE-SERVICE registry that is not a `cordis:service'.  The registration
;;;;     context, the row's configuration, the session-projection registry, and
;;;;     the optional agent registry are constructor arguments, so no body
;;;;     resolves a service through `cordis:context-get'.  ACTIVATE registers the
;;;;     `agentPreset' projection and the `session/event' bridge, keeping every
;;;;     disposer; DEACTIVATE runs them in reverse.
;;;;   The state types are the legacy module's structures
;;;;     PACKAGE.LISP imports the revision, definition, mount, and audit
;;;;     structures together with the registry's state accessors, so the legacy
;;;;     plain functions and this port's generic protocol read and write one set
;;;;     of objects.
;;;;   The registry protocol is generic
;;;;     Every registry operation below is a generic function with a method for
;;;;     this class and a forwarding method for the legacy class the tree still
;;;;     mounts, so a native consumer handed the legacy registry keeps working
;;;;     and the row can be swapped without moving a call.

(in-package #:eikonal.harness.native.agent-preset-registry)

;;; ---------------------------------------------------------------------------
;;; The state containers
;;; ---------------------------------------------------------------------------
;;; GENERATION, AGENT-PRESET-DEFINITION, ROW-AUDIT, and PRESET-MOUNT are the
;;; legacy module's structures (see PACKAGE.LISP).  A defstruct accessor is a
;;; plain function, so sharing the structure is what keeps a value readable under
;;; both spellings; only PRESET-TREE is this port's own class.

(define-service agent-preset-registry
    (:documentation
     "The registry of YAML-declared presets and the revisions Agents retain.

REGISTRY-OWNER is the context definitions are activated under (NIL when this
registry is read-only), POLICY the selection policy, and DEFINITIONS an EQUAL
table of id to definition record.  BINDINGS maps an Agent scope key to the
revision it joined, and GENERATIONS maps a revision scope key to that revision.
AGENTS is the optional agent registry SELECT reads a session's turn boundary
through.

The class is the domain registry and the base of the mounted service, so the
service IS a registry: a consumer method specialized on AGENT-PRESET-REGISTRY
also matches the object the adapter provides under
+AGENT-PRESETS-SERVICE-NAME+.

A plain DEFINE-SERVICE class, not a `cordis:service': the slot accessors name the
legacy module's own generic functions, which is the return half of the bridge.")
  ((registry-owner :initarg :owner :initform nil
                   :accessor agent-preset-registry-owner)
   (policy :initarg :policy :initform nil
           :accessor agent-preset-registry-policy)
   (definitions :initform (make-hash-table :test #'equal)
                :reader agent-preset-registry-definitions)
   (bindings :initform (make-hash-table :test #'equal)
             :reader agent-preset-registry-bindings)
   (generations :initform (make-hash-table :test #'equal)
                :reader agent-preset-registry-generations)
   (agents :initarg :agents :initform nil
           :reader agent-preset-registry-agents)
   (projection-handle :initform nil
                      :accessor agent-preset-registry-projection-handle)))

(defclass agent-presets-service (agent-preset-registry)
  ((context :initarg :context
            :reader agent-presets-service-context)
   (configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor agent-presets-service-configuration)
   (projections :initarg :projections
                :initform nil
                :reader agent-presets-service-projections)
   (disposers :initform '()
              :accessor agent-presets-service-disposers))
  (:default-initargs :name :agent-presets-service
                     :dependencies '())
  (:documentation
   "The native service the `agentPresets' row mounts.

CONTEXT is the registration context that owns the projection registration and the
`session/event' listener, and the context definitions activate under.
CONFIGURATION is the row's own configuration plist, resolved and validated at
construction.  PROJECTIONS is the session-projection registry the `agentPreset'
unit registers with, and AGENTS the optional agent registry SELECT reads a turn
boundary through; both are instances, handed in by the composition.

ACTIVATE registers the unit and the listener and stores every disposer;
DEACTIVATE runs them in reverse.  The class subclasses the registry, so its
object is what a consumer's registry-specialized method sees."))

(defun make-agent-presets-service (&rest initargs)
  "Construct the native agent-presets service from INITARGS."
  (apply #'make-instance 'agent-presets-service initargs))

(defun agent-preset-registry-p (value)
  "Whether VALUE is a preset registry."
  (typep value 'agent-preset-registry))

;;; ---------------------------------------------------------------------------
;;; The service configuration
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

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for a composition that asks first."
  (schemastery:schema-validate +agent-preset-registry-config-schema+ config))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION, signalling the framework's validation condition.

Construction calls this before the service registers anything, so an unusable
deployment leaves no half-mounted service behind."
  (multiple-value-bind (validated issues) (validate-config configuration)
    (when issues
      (error 'cordis:validation-error :issues issues))
    validated))

(defmethod initialize-instance :after ((service agent-presets-service)
                                       &key &allow-other-keys)
  "Resolve the owner and the policy before ACTIVATE registers anything.

The owner is the service's context: definitions activate under it and the
projection and listener are registered on it.  A configuration supplied by the
row is validated here, so `(list)' or an empty default fails the construction
rather than a later registration.  A service with neither a configuration nor an
explicit policy is refused: the deployment default is mandatory."
  (let ((context (agent-presets-service-context service))
        (configuration (agent-presets-service-configuration service)))
    (unless context
      (error "agent-presets-service requires :CONTEXT as a constructor argument"))
    (unless (agent-preset-registry-owner service)
      (setf (agent-preset-registry-owner service) context))
    (cond
      (configuration
       (let ((resolved (resolve-configuration configuration)))
         (setf (agent-presets-service-configuration service) resolved
               (agent-preset-registry-policy service)
               (make-agent-preset-policy
                :default (getf resolved :default)
                :selected-default (getf resolved :selected-default)))))
      ((agent-preset-registry-policy service) nil)
      (t
       ;; No configuration and no policy: validate the empty configuration so the
       ;; missing deployment default is the framework's validation refusal.
       (let ((resolved (resolve-configuration configuration)))
         (setf (agent-presets-service-configuration service) resolved
               (agent-preset-registry-policy service)
               (make-agent-preset-policy
                :default (getf resolved :default)))))))
  nil)

(defmethod service-ctx ((service agent-presets-service))
  "The registration context, so a legacy caller reads it without a framework slot."
  (agent-presets-service-context service))

(defmethod service-config ((service agent-presets-service))
  "The resolved configuration, so a legacy read answers what the source answered."
  (agent-presets-service-configuration service))

;;; ---------------------------------------------------------------------------
;;; The registry protocol
;;; ---------------------------------------------------------------------------
;;; Generic so a native consumer handed the legacy registry the tree still
;;; provides dispatches to the legacy implementation, while this registry runs
;;; the ported one.  The lambda lists are the source's.

(defgeneric agent-preset-registry-activate (registry definition)
  (:documentation
   "Activate DEFINITION's composition under REGISTRY's owner, answering DEFINITION.

A failure leaves the definition registered and broken, which is what the roster
reports."))

(defgeneric agent-preset-registry-register (registry config &key context)
  (:documentation
   "Register and eager-load CONFIG, answering an idempotent unregister function.

CONTEXT is the context to mount under, or NIL to use REGISTRY's owner."))

(defgeneric agent-preset-registry-unregister (registry id)
  (:documentation "Remove ID's definition and retire its revision once users leave."))

(defgeneric agent-preset-registry-collect (registry generation)
  (:documentation "Dispose GENERATION's scope once it is retired and unretained."))

(defgeneric agent-preset-registry-definition (registry id)
  (:documentation "The registered definition for ID, or NIL."))

(defgeneric agent-preset-definition-list (registry)
  (:documentation "Every registered definition, in registration order."))

(defgeneric agent-preset-registry-rows (registry)
  (:documentation "Every declared preset as a public record, sorted by order then identity."))

(defgeneric agent-preset-registry-roster (registry)
  (:documentation "The selection roster, each row marked when it is the default."))

(defgeneric agent-preset-registry-resolve (registry &optional id)
  (:documentation "Resolve one identity without starting an Agent."))

(defgeneric agent-preset-registry-document (registry id &optional dumper)
  (:documentation "Read one declaration's child plugin list as YAML, for viewing only."))

(defgeneric agent-preset-registry-composition-inventory (registry)
  (:documentation "Read plugin rows without creating an Agent."))

(defgeneric agent-preset-registry-generation-for (registry ctx)
  (:documentation "The retained revision CTX is parented to, or NIL."))

(defgeneric agent-preset-registry-composed-preset (registry ctx)
  (:documentation "The preset identity a live Agent uses, or NIL."))

(defgeneric agent-preset-registry-bind (registry ctx generation)
  (:documentation "Bind CTX's scope to GENERATION, answering the preset identity."))

(defgeneric agent-preset-registry-mount (registry ctx &optional id)
  (:documentation "Bind an unpublished Agent context to the current preset revision."))

(defgeneric agent-preset-registry-compose-from (registry ctx parent-ctx)
  (:documentation "Join CTX to the exact revision PARENT-CTX retains."))

(defgeneric agent-preset-registry-recompose (registry ctx id)
  (:documentation "Rebind a blank Agent to ID, answering the bound identity."))

(defgeneric agent-preset-registry-retain (registry id)
  (:documentation "Retain ID's live revision for one reader, answering its GENERATION."))

(defgeneric agent-preset-registry-release (registry generation)
  (:documentation "Release one reader's retention of GENERATION."))

(defgeneric agent-preset-registry-preset-for-session (registry session)
  (:documentation
   "The preset id SESSION is recorded as running, or NIL when none is recorded."))

(defgeneric agent-preset-registry-select (registry session id
                                         &key boundary projections ctx)
  (:documentation "Commit ID as SESSION's preset while it is still blank."))

;;; ---------------------------------------------------------------------------
;;; Definition records
;;; ---------------------------------------------------------------------------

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

(defmethod agent-preset-registry-definition ((registry agent-preset-registry) id)
  "The registered definition for ID, or NIL."
  (gethash id (agent-preset-registry-definitions registry)))

(defmethod agent-preset-definition-list ((registry agent-preset-registry))
  "Every registered definition, in registration order."
  (let ((definitions '()))
    (maphash (lambda (id definition)
               (declare (ignore id))
               (push definition definitions))
             (agent-preset-registry-definitions registry))
    (nreverse definitions)))

(defmethod agent-preset-registry-activate
    ((registry agent-preset-registry) definition)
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

(defmethod agent-preset-registry-register
    ((registry agent-preset-registry) config &key context)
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

(defmethod agent-preset-registry-unregister ((registry agent-preset-registry) id)
  "Remove ID's definition and retire its revision once its users leave."
  (let ((definition (gethash id (agent-preset-registry-definitions registry))))
    (when definition
      (remhash id (agent-preset-registry-definitions registry))
      (let ((generation (agent-preset-definition-generation definition)))
        (when generation
          (setf (generation-retired generation) t)
          (agent-preset-registry-collect registry generation))))
    nil))

(defmethod agent-preset-registry-collect
    ((registry agent-preset-registry) generation)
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

(defmethod agent-preset-registry-rows ((registry agent-preset-registry))
  "Every declared preset as a public record, sorted by order then identity."
  (agent-preset-rows (%definition-plists registry)))

(defmethod agent-preset-registry-roster ((registry agent-preset-registry))
  "The selection roster, each row marked when it is the default."
  (agent-preset-roster (%definition-plists registry)
                       (agent-preset-default-id (agent-preset-registry-policy registry))))

(defmethod agent-preset-registry-resolve ((registry agent-preset-registry) &optional id)
  "Resolve one identity without starting an Agent."
  (agent-preset-resolve (%definition-plists registry)
                        (agent-preset-registry-policy registry)
                        id))

(defmethod agent-preset-registry-document
    ((registry agent-preset-registry) id &optional (dumper #'entry-list-yaml))
  "Read one declaration's child plugin list as YAML, for viewing only."
  (agent-preset-document (%definition-plists registry) id dumper))

(defun %inactive-evaluator (expression)
  "The evaluator a declared-composition read uses: no mount, no answer."
  (declare (ignore expression))
  (error "Inactive definition"))

(defmethod agent-preset-registry-composition-inventory ((registry agent-preset-registry))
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

(defmethod agent-preset-registry-generation-for
    ((registry agent-preset-registry) ctx)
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

(defmethod agent-preset-registry-composed-preset
    ((registry agent-preset-registry) ctx)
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

(defmethod agent-preset-registry-bind
    ((registry agent-preset-registry) ctx generation)
  "Bind CTX's scope to GENERATION, answering the preset identity."
  (%bind registry ctx generation)
  (preset-mount-preset-id (generation-mount generation)))

(defmethod agent-preset-registry-mount
    ((registry agent-preset-registry) ctx &optional id)
  "Bind an unpublished Agent context to the current preset revision.

CTX is an Agent context from its setup callback; ID an explicit preset, or the
default.  Answers the bound preset identity."
  (let ((generation (agent-preset-registry-retain
                     registry (or id (agent-preset-default-id
                                       (agent-preset-registry-policy registry))))))
    (unwind-protect
         (agent-preset-registry-bind registry ctx generation)
      (agent-preset-registry-release registry generation))))

(defmethod agent-preset-registry-compose-from
    ((registry agent-preset-registry) ctx parent-ctx)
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

(defmethod agent-preset-registry-recompose
    ((registry agent-preset-registry) ctx id)
  "Rebind a blank Agent to ID, answering the bound identity.

The caller owns the blank-session check; a recomposition only changes which
revision this context runs under."
  (agent-preset-registry-mount registry ctx id))

;;; ---------------------------------------------------------------------------
;;; Revision retention
;;; ---------------------------------------------------------------------------

(defmethod agent-preset-registry-retain ((registry agent-preset-registry) id)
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

(defmethod agent-preset-registry-release
    ((registry agent-preset-registry) generation)
  "Release one reader's retention of GENERATION."
  (when (plusp (generation-users generation))
    (decf (generation-users generation)))
  (agent-preset-registry-collect registry generation)
  nil)

;;; ---------------------------------------------------------------------------
;;; Selection
;;; ---------------------------------------------------------------------------

(defmethod agent-preset-registry-preset-for-session
    ((registry agent-preset-registry) session)
  "The preset id SESSION is recorded as running, or NIL when none is recorded.

Answers the `agentPreset' fold: the header's preset for a session that never
switched, or the last committed selection.  A caller asks the owning service, so it
never has to know the projection key, whether the unit is currently registered, or
which plugin registered it — the retained handle folds on demand.

This is the port's `ctx.agentPresets.presetForSession(session)'."
  (let ((handle (agent-preset-registry-projection-handle registry)))
    (and handle
         (projection-handle-state-of handle session))))

(defun selection-locked-p (boundary)
  "Whether a session's turn boundary has left the blank window.

BOUNDARY is the `turnBoundary' projection state.  An open turn, or any completed
turn, fixes the composition; an absent boundary means nothing has started."
  (and boundary
       (or (not (null (getf boundary :open-turn-start-seq)))
           (and (numberp (getf boundary :last-turn))
                (plusp (getf boundary :last-turn))))
       t))

(defmethod agent-preset-registry-select
    ((registry agent-preset-registry) session id
     &key boundary projections ctx)
  "Commit ID as SESSION's preset while it is still blank.

BOUNDARY is the session's `turnBoundary' state; when PROJECTIONS is supplied the
state is read from it instead, which is how the service answers without a caller
threading projection state through.  A started conversation signals
`agent-preset/locked'.

The registry's AGENTS instance, when the composition supplied one, is the third
source of that state; it is a constructor argument, so no body resolves it from
the tree.

A session that already runs this exact revision — the definition's live revision
is the one CTX is bound to and the durable projection already names ID — is left
alone: nothing is appended and nothing is announced, because the composition did
not change.

The selection is otherwise appended as the log-only `agent-preset/selected'
event so a resume or fork rebuilds the same composition.  Answers the committed
identity."
  (let* ((agents (agent-preset-registry-agents registry))
         (boundary (or boundary
                       (and agents
                            (agent-registry-turn-boundary-of agents session))
                       (and projections
                            (nth-value 0 (session-projection-registry-state-of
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
                               (projection-handle-state-of handle session))))
          (when (and ctx
                     (eq (agent-preset-registry-generation-for registry ctx) generation)
                     (equal projected id))
            (return-from agent-preset-registry-select id)))))
    (eikonal.harness.core.session:session-append session +agent-preset-selected-event+
                                                (list :agent-preset id))
    id))

;;; ---------------------------------------------------------------------------
;;; The lifecycle
;;; ---------------------------------------------------------------------------

(defmethod activate ((registry agent-presets-service))
  "Register the `agentPreset' projection and the selection announcement.

Every registration's disposer is kept the moment it lands, so a later failure is
withdrawn through DEACTIVATE.  The projection registry is optional: a deployment
without session projections still answers the roster and the composition
inventory, it just cannot answer PRESET-FOR-SESSION."
  (let ((ctx (agent-presets-service-context registry))
        (projections (agent-presets-service-projections registry))
        (disposers '()))
    (unless ctx
      (error "agent-presets-service requires a :CONTEXT instance"))
    (setf (agent-presets-service-disposers registry) '()
          (agent-preset-registry-projection-handle registry) nil)
    (labels ((keep (dispose)
               (setf disposers (append disposers (list dispose))
                     (agent-presets-service-disposers registry) disposers)))
      (handler-case
          (progn
            (when projections
              (let ((handle
                      (session-projection-registry-register
                       projections ctx (agent-preset-projection-definition))))
                (setf (agent-preset-registry-projection-handle registry) handle)
                (keep (lambda () (projection-handle-dispose handle)))))
            ;; A committed selection is announced on the hosting context, which is
            ;; what a client watching the roster listens to.  The request is the
            ;; service's own subscription, so it lives and dies with the service's
            ;; fiber.
            (keep (context-on
                   ctx 'session/event
                   (lambda (session event)
                     (when (eq (event-type event) +agent-preset-selected-event+)
                       (context-emit ctx 'agent-preset/selected
                                     (session-id session)
                                     (getf (event-data event) :agent-preset)))
                     nil)))
            registry)
        (error (condition)
          (deactivate registry)
          (error condition))))))

(defmethod deactivate ((registry agent-presets-service))
  "Run every registration's disposer, in reverse registration order.

Safe after a partial ACTIVATE: an empty disposer list is a no-op and a released
handle is already disposed."
  (dolist (dispose (reverse (agent-presets-service-disposers registry)))
    (funcall dispose))
  (setf (agent-presets-service-disposers registry) '()
        (agent-preset-registry-projection-handle registry) nil)
  (values))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, native consumer over the legacy provider
;;; ---------------------------------------------------------------------------
;;; The tree's row still mounts the legacy service, and a native consumer may be
;;; handed that instance.  Every generic above therefore forwards a legacy
;;; registry to the legacy implementation, so both spellings answer from the same
;;; state.  The shared structures and declarations (PACKAGE.LISP) make the values
;;; cross unchanged.
;;;
;;; The other direction needs no forwarding methods: the native registry's state
;;; accessors and state structures ARE the legacy module's, so the legacy plain
;;; functions already operate on an instance this port produces.

(defmethod agent-preset-registry-activate
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     definition)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-activate
   registry definition))

(defmethod agent-preset-registry-register
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     config &key context)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-register
   registry config :context context))

(defmethod agent-preset-registry-unregister
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry) id)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-unregister
   registry id))

(defmethod agent-preset-registry-collect
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     generation)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-collect
   registry generation))

(defmethod agent-preset-registry-definition
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry) id)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-definition
   registry id))

(defmethod agent-preset-definition-list
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry))
  (eikonal.harness.preset.agent-preset-registry:agent-preset-definition-list registry))

(defmethod agent-preset-registry-rows
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry))
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-rows registry))

(defmethod agent-preset-registry-roster
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry))
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-roster registry))

(defmethod agent-preset-registry-resolve
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     &optional id)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-resolve
   registry id))

(defmethod agent-preset-registry-document
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     id &optional (dumper #'entry-list-yaml))
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-document
   registry id dumper))

(defmethod agent-preset-registry-composition-inventory
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry))
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-composition-inventory
   registry))

(defmethod agent-preset-registry-generation-for
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry) ctx)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-generation-for
   registry ctx))

(defmethod agent-preset-registry-composed-preset
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry) ctx)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-composed-preset
   registry ctx))

(defmethod agent-preset-registry-bind
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     ctx generation)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-bind
   registry ctx generation))

(defmethod agent-preset-registry-mount
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     ctx &optional id)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-mount
   registry ctx id))

(defmethod agent-preset-registry-compose-from
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     ctx parent-ctx)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-compose-from
   registry ctx parent-ctx))

(defmethod agent-preset-registry-recompose
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     ctx id)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-recompose
   registry ctx id))

(defmethod agent-preset-registry-retain
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry) id)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-retain
   registry id))

(defmethod agent-preset-registry-release
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     generation)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-release
   registry generation))

(defmethod agent-preset-registry-preset-for-session
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     session)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-preset-for-session
   registry session))

(defmethod agent-preset-registry-select
    ((registry eikonal.harness.preset.agent-preset-registry:agent-preset-registry)
     session id &key boundary projections ctx)
  (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-select
   registry session id :boundary boundary :projections projections :ctx ctx))

;;; The legacy class keeps the framework SERVICE-CTX method, because
;;; `cordis:service' supplies it and the legacy `initialize-instance' reads it.
;;; Only the native subclass needs the constructor-argument method above.
