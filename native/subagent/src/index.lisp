;;;; index.lisp --- the subagent capability seam
;;;;
;;;; Port of `packages/subagent/subagent/src/index.ts'.  A named-provider
;;;; registry plus a capability-validating start API, registered as the
;;;; `subagents' service.  Providers establish a child before answering its run,
;;;; so fulfilment is the single publication and ownership-transfer boundary.
;;;;
;;;; Multiple providers coexist: each registers under a unique name and callers
;;;; select one by name.
;;;
;;;; This package owns the Service Definition role of the capability seam.
;;;; Service Providers (`ACTIVATION.LISP' in this system and the
;;;; `fork'/'spawn' providers) and the model-facing consumer
;;;; (`eikonal.harness.tool-subagent') are separate systems.
;;;;
;;;; Public operations express caller intent: START answers one published owned
;;;; one-shot run, START-CONTINUABLE establishes a durable continuable child, and
;;;; SEND-MESSAGE steers between adjacent Agents without exposing whether a child
;;;; is resident.  Continuable children never become a SubagentRun: the
;;;; continuation manager holds their `AgentHandle' directly and orders every
;;;; turn through the child's own inbox, so providers contribute only the
;;;; detached creation spec and see no handle, turn, or teardown.  Child and
;;;; descendant discovery read the live session store and optional session
;;;; persistence directly and do not require that continuation runtime.
;;;;
;;;; Same-process providers are trusted typed collaborators.  Requests, provider
;;;; descriptors, results, and lifecycle payloads are borrowed immutable values;
;;;; serialization and hostile-input validation belong at real process, worker,
;;;; persistence, and model boundaries.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service name is the symbol SUBAGENTS, not the string "subagents"
;;;;     `super(ctx, 'subagents')' names the service with a string and a consumer
;;;;     reads it as the property `ctx.subagents'.  This port resolves a service by
;;;;     the name it was registered under and its convention for a camelCase
;;;;     property is a kebab-case symbol, so the name is +SUBAGENTS-SERVICE-NAME+.
;;;;   `TypertRemoteService' is `CORDIS:SERVICE'
;;;;     The superclass exists to publish `@Remote' members over typert's RPC
;;;;     transport, which this port does not carry.  Its one other contribution is
;;;;     registering the service under its name, which CORDIS:SERVICE already does.
;;;;   The three `@Remote' members are ordinary local functions
;;;;     `remoteExportList', `prompt', and `interruptByParent' are reached by an RPC
;;;;     layer that does not exist here, so each is a plain function a local caller
;;;;     invokes.  Their payload checks and refusal funnels stay: they are the
;;;;     contract, not the transport.
;;;;   `RemoteError' is CONTROL-REQUEST-ERROR or CONTROL-REFUSAL-ERROR
;;;;     A malformed payload is the first, an admission failure the second; both
;;;;     carry the code, message, and details the wire would have carried.
;;;;   `ctx.inject' is CORDIS:CONTEXT-INJECT
;;;;     The same construct, so the settings section, the continuation manager, and
;;;;     the three projection units mount and unmount with the services they read.
;;;;   The settings source is a thunk, not a field holding a config
;;;;     The original keeps `settingsSource: () => Config'; here it is the SOURCE
;;;;     slot holding the same thunk, and SUBAGENT-RUNTIME-MAX-DEPTH reads it.
;;;;   Provider order is kept beside the table
;;;;     `Map' iterates in insertion order; a Common Lisp hash table does not, so
;;;;     the registry keeps PROVIDER-ORDER and LIST answers from it.
;;;;   `await' is a plain call, and `Promise.catch' has no counterpart
;;;;     Every awaited step answers its value directly.  The one promise artefact
;;;;     that survives in the original — `void run.result.catch(() => undefined)',
;;;;     which exists only to suppress an unhandled-rejection report — is omitted:
;;;;     a Common Lisp completion holds its rejection until someone reads it, so
;;;;     there is nothing for an unhandled rejection to warn about.
;;;;   `canonicalClientTimeZone' is reproduced without `Intl' canonicalization
;;;;     `@deepseek-ai/dsh-util-time' is not part of this port, so the strict
;;;;     profile — empty, whitespace-padded, and non-Area/Location names are
;;;;     refused — is checked here.  The original then resolves the name through
;;;;     `Intl.DateTimeFormat', which needs the host's IANA database; an accepted
;;;;     name is recorded as the caller spelled it.
;;;;   `invariant.ts' is not ported
;;;;     Its declarations belong to `@deepseek-ai/dsh-invariants', which this port
;;;;     records as not ported, so there is nothing for it to register with.

(in-package #:eikonal.harness.native.subagent)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +subagent-settings-namespace+ "subagent"
  :test #'equalp
  :documentation "The settings section this service installs, the original's literal 'subagent'.")

(alexandria:define-constant +iana-time-zone-pattern+ "^[A-Za-z][A-Za-z0-9_+.-]*(?:/[A-Za-z0-9_+.-]+)+$"
  :test #'equalp
  :documentation "The strict browser-zone profile: an IANA Area/Location identifier.

Requires at least one slash, which is what tells a zone name apart from a
fixed-offset string a browser would never report.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defconfig-view subagent-config
    (:documentation
     "The subagent service's resolved configuration, as an object.

The composition entry and the settings section are wire plists; this is the view
the accessors and the validate hook read, so a section field is named rather than
looked up by keyword."
     :schema +config-schema+
     :schema-documentation
     "Host configuration for continuable subagent capacity.

`:MAX-DEPTH' is the default delegation depth for tools without an explicit limit
and `:MAX-ACTIVE-SUBAGENTS' the number of live children that may share
uninterrupted continuable parent links.  Both are multiples of one within the
safe-integer range, which is the original's `.step(1).min(0).max(…)' chain.")
  (max-depth
   :type :number :step 1 :min 0 :max +max-safe-integer+ :schema-default 1)
  (max-active-subagents
   :type :number :step 1 :min 1 :max +max-safe-integer+ :schema-default 8))

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for its configuration slot."
  (schema-validate +config-schema+ config))

(defun resolve-subagent-config (config)
  "Validate and default CONFIG, or refuse it with the schema's issues.

The legacy loader ran the schema before the service saw the row; a native service
has no such channel, so ACTIVATE resolves the entry once and every reader sees the
schema defaults (`:max-depth` and `:max-active-subagents`)."
  (multiple-value-bind (value issues) (validate-config (or config '()))
    (when issues
      (error 'validation-error :issues issues))
    value))

;;; ---------------------------------------------------------------------------
;;; The payload checks' wire projection
;;; ---------------------------------------------------------------------------

(defun %canonical-client-time-zone (value)
  "Validate VALUE as a browser zone name, answering it or NIL.

`@deepseek-ai/dsh-util-time' is not part of this port, so its profile is
reproduced here: `UTC' or an IANA Area/Location identifier, neither empty nor
whitespace-padded, and a name that is not a string is unusable.  The original
then canonicalizes the accepted name through `Intl.DateTimeFormat', which resolves
an alias against the host's IANA database; that database is not part of this port,
so an accepted name is answered unchanged and is recorded as the caller spelled
it."
  (when (and (stringp value)
             (plusp (length value))
             (string= value
                      (string-trim '(#\Space #\Tab #\Newline #\Return #\Page)
                                   value))
             (or (string= value "UTC")
                 (multiple-value-bind (start end)
                     (cl-ppcre:scan +iana-time-zone-pattern+ value)
                   (and start (zerop start) (eql end (length value))))))
    value))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service subagent-runtime
    (:documentation
     "Named provider registry with one-shot runs, durable discovery, and
continuable-child operations, registered as the `subagents' service.

The registry itself holds no child: a one-shot run is published to its holder and
a continuable child to the continuation manager, so this service is a routing
surface rather than a lifetime owner.

CONTEXT is the registration context the service logs through, dispatches provider
events on, and scopes the continuation owner.  SERVICES is the SUBAGENT-SERVICES
bundle of neighbour instances the composition supplies; CONFIGURATION is the row's
settings.  All three are constructor arguments, so no body resolves a service out
of the tree.")
  ((context :initarg :context :reader subagent-runtime-context)
   (services :initarg :services :initform nil :reader subagent-runtime-services)
   (configuration :initarg :configuration :initarg :config :initform nil
                  :accessor subagent-runtime-configuration)
   (source :initform nil :accessor subagent-runtime-source)
   (providers :initform (make-hash-table :test #'equal)
              :reader subagent-runtime-providers)
   (provider-order :initform '() :accessor subagent-runtime-provider-order)
   (continuations :initform nil :accessor subagent-runtime-continuations)
   (emit-lifecycle :initform nil :accessor subagent-runtime-emit-lifecycle)
   (disposers :initform '() :accessor subagent-runtime-disposers)))

(defun subagent-runtime-config (runtime)
  "RUNTIME's currently authoritative configuration as a SUBAGENT-CONFIG."
  (make-subagent-config (funcall (subagent-runtime-source runtime))))

(defun subagent-runtime-max-depth (runtime)
  "The currently authoritative default delegation depth of RUNTIME.

Read through the settings source, so a section the deployment edited answers
without the service being reloaded."
  (subagent-config-max-depth (subagent-runtime-config runtime)))

(defun subagent-runtime-max-active-subagents (runtime)
  "The currently authoritative live-continuable-child capacity of RUNTIME."
  (subagent-config-max-active-subagents (subagent-runtime-config runtime)))

(defmethod initialize-instance :after ((runtime subagent-runtime)
                                       &key &allow-other-keys)
  "Refuse a construction without a registration context, then validate the entry.

The context owns the lifecycle emitter's scoped dispatch, the provider events, and
the continuation manager's structural scope; a service built without one could not
be stopped on the fiber that provided it.  Only the entry shape is checked here:
activation is what installs the settings section, the manager, and the projections."
  (unless (subagent-runtime-context runtime)
    (error "native subagent runtime requires :CONTEXT as a constructor argument"))
  (let ((config (resolve-subagent-config (subagent-runtime-configuration runtime))))
    (setf (subagent-runtime-configuration runtime) config)
    (assert-subagent-max-depth
     (subagent-config-max-depth (make-subagent-config config))))
  nil)

(defmethod activate ((runtime subagent-runtime))
  "Install the settings section, the continuation manager, and the projections.

Every registration's disposer is kept newest-first; DEACTIVATE runs them in
reverse.  A failed activation runs DEACTIVATE, so a partial start leaves nothing
behind.  The lifecycle emitter goes first because the manager's observer publishes
through it."
  (let* ((ctx (subagent-runtime-context runtime))
         (services (subagent-runtime-services runtime))
         (config (resolve-subagent-config (subagent-runtime-configuration runtime)))
         (disposers '()))
    (setf (subagent-runtime-disposers runtime) '()
          (subagent-runtime-source runtime) (lambda () config))
    (labels ((keep (dispose)
               (when dispose
                 (setf disposers (cons dispose disposers)
                       (subagent-runtime-disposers runtime) disposers))))
      (handler-case
          (progn
            (setf (subagent-runtime-emit-lifecycle runtime)
                  (create-lifecycle-emitter
                   ctx (lambda (parent) (scope-target ctx runtime parent))))
            ;; The settings section layers the user document over the row's entry.
            (let ((settings (subagent-services-settings services)))
              (when settings
                ;; The section gets its own structural scope, so DEACTIVATE withdraws
                ;; it even when the service's own registration context outlives the
                ;; fiber that mounted it.
                (let ((scope (cordis:context-plugin
                ctx (lambda (&rest arguments)
                      (declare (ignore arguments))
                      nil))))
                  (keep (lambda () (cordis:fiber-dispose scope)))
                  (settings-install-section
                   settings (cordis:fiber-ctx scope)
                   +subagent-settings-namespace+ +config-schema+ config
                   (list :validate
                         (lambda (value)
                           (assert-subagent-max-depth
                            (subagent-config-max-depth (make-subagent-config value))))
                         :set-source
                         (lambda (source)
                           (setf (subagent-runtime-source runtime) source))
                         :on-change (lambda () nil))
                   :owner ctx))))
            ;; The continuable manager exists only when the live Agent registry does.
            (when (subagent-services-agents services)
              (let ((manager
                      (make-subagent-continuation-manager
                       ctx
                       (list :prepare-continuable
                             (lambda (name request)
                               (%prepare-continuable runtime name request))
                             :observe-activation
                             (lambda (provider child-id parent)
                               (create-activation-observer
                                (subagent-runtime-emit-lifecycle runtime)
                                provider child-id parent)))
                       (lambda () (subagent-runtime-max-active-subagents runtime))
                       services)))
                (setf (subagent-runtime-continuations runtime) manager)
                (keep (lambda ()
                        (when (eq (subagent-runtime-continuations runtime) manager)
                          (setf (subagent-runtime-continuations runtime) nil))
                        (dispose-subagent-continuation-manager manager)))))
            ;; The three host projection units, when a registry is mounted.
            (let ((projections (subagent-services-projections services)))
              (when projections
                (dolist (definition (list subagent-catalog-projection-definition
                                          subagent-timing-projection-definition
                                          subagent-identity-projection-definition))
                  (let ((handle (session-projection-registry-register
                                 projections ctx definition)))
                    (keep (lambda () (projection-handle-dispose handle)))))))
            (setf (subagent-runtime-disposers runtime) (nreverse disposers))
            runtime)
        (error (condition)
          (deactivate runtime)
          (error condition))))))

(defmethod deactivate ((runtime subagent-runtime))
  "Run every registration's disposer, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is a no-op and the manager's own
dispose tolerates a start that never completed."
  (dolist (dispose (subagent-runtime-disposers runtime))
    (funcall dispose))
  (setf (subagent-runtime-disposers runtime) '()
        (subagent-runtime-continuations runtime) nil)
  (values))

;;; ---------------------------------------------------------------------------
;;; The provider registry
;;; ---------------------------------------------------------------------------

(defun subagent-runtime-register-provider (runtime provider)
  "Register PROVIDER under its name and answer the exact Cordis effect disposer.

Registration is effect-scoped and HMR safe; removing a provider blocks new starts
but does not revoke runs that were already returned to their holders.

Signals DUPLICATE-PROVIDER-ERROR when the name is taken, and re-signals a
`subagent/provider-added' listener's failure after unregistering — a listener
failure rolls the registration back, which is the fail-loud semantics the rest of
the repository's registrations follow."
  (let ((name (subagent-provider-name provider))
        (ctx (subagent-runtime-context runtime)))
    (cordis:context-effect
     ctx
     (lambda ()
       (when (gethash name (subagent-runtime-providers runtime))
         (error 'duplicate-provider-error
                :message
                (format nil "a subagent provider named \"~a\" is already registered"
                        name)))
       (setf (gethash name (subagent-runtime-providers runtime)) provider)
       (push name (subagent-runtime-provider-order runtime))
       (let ((rollback
               (lambda ()
                 (remhash name (subagent-runtime-providers runtime))
                 (setf (subagent-runtime-provider-order runtime)
                       (delete name (subagent-runtime-provider-order runtime)
                               :test #'equal :count 1))
                 (lifecycle-emitter-emit
                  (subagent-runtime-emit-lifecycle runtime)
                  'subagent/provider-removed name)
                 nil)))
         ;; Written out rather than left to the effect machinery: an effect drains
         ;; only what a normal return hands back, so a throwing announcement would
         ;; otherwise leak the entry it had just inserted.
         (handler-case
             (progn
               (cordis:context-emit ctx 'subagent/provider-added provider)
               rollback)
           (error (condition)
             (funcall rollback)
             (error condition)))))
     "subagents.registerProvider()")))

(defun subagent-runtime-get-provider (runtime name)
  "RUNTIME's provider registered under NAME, or NIL when absent."
  (gethash name (subagent-runtime-providers runtime)))

(defun subagent-runtime-list (runtime)
  "The registered provider names of RUNTIME, in registration order, as a vector.

A vector because the original answers an array; the order is the registry's own,
kept beside the table because a Common Lisp hash table does not iterate in
insertion order."
  (coerce (reverse (subagent-runtime-provider-order runtime)) 'vector))

(defun expect-provider (runtime name)
  "RUNTIME's provider registered under NAME, or fail loud."
  (or (subagent-runtime-get-provider runtime name)
      (error 'no-provider-error
             :provider-name name
             :message (format nil "no subagent provider registered for \"~a\"" name))))

(defun assert-capabilities (provider request)
  "Refuse the first capability REQUEST needs that PROVIDER does not declare.

`SubagentCapabilities' is the provider's start-time contract, so a request that
reaches a provider without it is a caller error rather than a provider failure."
  (let ((capabilities (subagent-provider-capabilities provider))
        (name (subagent-provider-name provider)))
    (flet ((demand (needed predicate capability)
             (when (and needed (not (funcall predicate capabilities)))
               (error 'unsupported-capability-error
                      :capability capability
                      :message
                      (format nil
                              "subagent provider \"~a\" does not support the \"~a\" capability"
                              name capability)))))
      (demand (member :agent-options request)
              #'subagent-capabilities-agent-options-p
              "agentOptions")
      (demand (member :output-schema request)
              #'subagent-capabilities-output-schema-p
              "outputSchema")
      (demand (member :max-depth request)
              #'subagent-capabilities-depth-limit-p
              "depthLimit")
      (demand (member :tool-filter request)
              #'subagent-capabilities-tool-filter-p
              "toolFilter")
      (demand (member :persona request)
              #'subagent-capabilities-persona-p
              "persona")
      (demand (member :agent-preset request)
              #'subagent-capabilities-agent-preset-p
              "agentPreset"))))

;;; ---------------------------------------------------------------------------
;;; One-shot delegation
;;; ---------------------------------------------------------------------------

(defun subagent-runtime-start (runtime name request)
  "Establish a published child on the provider named NAME.

Capability and semantic checks run before delegation.  Provider ownership lasts
until the provider answers; a refusal therefore has no run for the caller to
dispose and emits no run lifecycle events, while post-publication turn and
infrastructure failures settle through the answered run.

A catalog append failure disposes the run and contains its teardown failure; the
caller receives the catalog error even then.

Answers the published holder-owned run."
  (let ((provider (expect-provider runtime name)))
    (assert-capabilities provider request)
    (assert-subagent-max-depth (getf request :max-depth))
    (when (member :output-schema request)
      (assert-object-json-schema (getf request :output-schema)))
    (let* ((descriptor
             (snapshot-subagent-descriptor
              (append (list :mode :one-shot :provider name)
                      (when (member :label request)
                        (list :label (getf request :label))))))
           (run (funcall (subagent-provider-start provider)
                         (append request
                                 (list :descriptor descriptor
                                       :context (subagent-runtime-context runtime)
                                       :services (subagent-runtime-services runtime)))))
           (local (subagent-run-local-agent run))
           (child (and local (agent-session local))))
      (when child
        (handler-case
            (establish-catalog-child (agent-session (getf request :parent))
                                     (session-header child)
                                     descriptor)
          (error (condition)
            ;; No caller receives this run, and the catalog error owns the failed
            ;; start: the run is disposed before that error is re-signalled, and a
            ;; teardown that also fails is contained rather than masking it.
            (handler-case (funcall (subagent-run-dispose run))
              (error (cleanup)
                (cordis:logger-warn
                 (cordis:context-logger (subagent-runtime-context runtime))
                 "~a"
                 (format nil
                         "subagent: disposal after catalog append failure also failed: ~a"
                         (render-thrown cleanup)))))
            (error condition))))
      (observe-run (subagent-runtime-emit-lifecycle runtime) name
                   (getf request :parent) run))))

;;; ---------------------------------------------------------------------------
;;; Continuable delegation
;;; ---------------------------------------------------------------------------

(defun require-continuations (runtime)
  "RUNTIME's continuation manager, or fail loud.

A manager-less composition cannot own a live Activation, so this is the one
refusal every continuable operation shares."
  (or (subagent-runtime-continuations runtime)
      (error 'continuation-unavailable-error
             :message "continuable subagents require the agents service")))

(defun %prepare-continuable (runtime name request)
  "Resolve one provider's detached continuable-creation contribution.

Method presence on the provider IS the capability, so a provider without it is
rejected before the manager reserves any child resources."
  (let* ((provider (expect-provider runtime name))
         (prepare (subagent-provider-prepare-continuable provider)))
    (unless prepare
      (error 'unsupported-capability-error
             :capability :prepare-continuable
             :message
             (format nil
                     "subagent provider \"~a\" does not support continuable children (no prepareContinuable capability)"
                     (subagent-provider-name provider))))
    (funcall prepare request)))

(defun subagent-runtime-start-continuable (runtime spec)
  "Establish one durable continuable child and deliver its initial prompt.

Answers at the child's inbox acceptance of that prompt, without waiting for the
turn to start or for the message to reach the Session log; any earlier failure
raises with no ids and rolls the child back entirely.  Answers
`(:CHILD-ID … :MESSAGE-ID …)'."
  (subagent-continuation-start-continuable (require-continuations runtime) spec))

(defun subagent-runtime-send-message (runtime sender target-id content options)
  "Steer one model-authored message to SENDER's direct parent or direct child.

A running target admits it at the nearest step boundary; an idle target starts a
turn, and an absent direct child cold-resumes from persistence.  The manager
derives durable sender attribution from the exact live SENDER.  Caller
cancellation stops only pre-acceptance work.

Answers the accepted message's inbox id."
  (subagent-continuation-send-message
   (require-continuations runtime) sender target-id content options))

(defmethod subagent-runtime-deliver-prompt
    ((runtime subagent-runtime) parent child-id content source signal delivery)
  "Deliver one host-protocol message to a direct continuable child.

DELIVERY is :QUEUE for a distinct turn or :STEER for the nearest step.  Answers
the accepted message's inbox id.  See INTERNAL.LISP for why this is a generic
function rather than a member of the published surface."
  (let ((manager (require-continuations runtime))
        ;; The control layer documents both spellings — a decoded payload carries
        ;; the wire string and an in-process caller a keyword — so the dispatch must
        ;; read both, or a validated "steer" would be delivered as a queued turn.
        (steer (or (eq delivery :steer)
                   (and (stringp delivery) (string-equal delivery "steer")))))
    (if steer
        (subagent-continuation-steer-prompt
         manager parent child-id content source signal)
        (subagent-continuation-queue-prompt
         manager parent child-id content source signal))))

(defun subagent-runtime-interrupt (runtime target-session-id authority)
  "Interrupt one live continuable child's current turn under AUTHORITY.

Fire-and-return: the cancel signal is issued before this returns, but the target
may keep running until it observes the signal.  Unclaimed pending inbox work, the
Activation, and published descendants are preserved; claimed work is not
requeued.  Once the interrupted driver is idle, a waking send resumes the parked
FIFO queue.  An absent target — including a one-shot or unknown id — is an
accepted no-op, as is a manager-less composition.

Signals UNAUTHORIZED-ERROR when AUTHORITY does not own the live target."
  (let ((manager (subagent-runtime-continuations runtime)))
    (when manager
      (subagent-continuation-interrupt manager target-session-id authority))))

(defun subagent-runtime-drain-continuable-descendants (runtime parents)
  "Close continuable admission below the exact live parent Agents PARENTS.

Stops only their visible descendant Activations, then releases those forests
child-first.  The scoped cutoff lasts until each exact parent leaves the
registry; unrelated parent trees remain live.  A manager-less composition is an
accepted no-op, because nothing was ever materialized."
  (let ((manager (subagent-runtime-continuations runtime)))
    (when manager
      (subagent-continuation-drain-descendants manager parents))))

(defun subagent-runtime-drain-continuable-children (runtime parent child-ids)
  "Release selected resident continuable direct children of one exact live PARENT.

Other children of the same parent remain admitted and resident.  Absent targets
and a manager-less composition are accepted no-ops.

Signals UNAUTHORIZED-ERROR when a resident target belongs to a different parent
or the supplied parent identity is stale."
  (let ((manager (subagent-runtime-continuations runtime)))
    (when manager
      (subagent-continuation-drain-children manager parent child-ids))))

;;; ---------------------------------------------------------------------------
;;; Discovery
;;; ---------------------------------------------------------------------------

(defun subagent-runtime-list-children (runtime parent-session-id &optional signal)
  "Enumerate PARENT-SESSION-ID's direct session-backed subagents, as a list.

No Agent is loaded or resumed.  The Session query service supplies one
live-preferred corpus and shared point observations; the projection cache
supplies immutable descriptor hits without opening cold logs.

Answers children and per-child diagnostics ordered by `createdAt', then id.
Signals SUBAGENT-ERROR when the projection registry or the session store is not
mounted, or the caller cancels the listing."
  (list-children (subagent-runtime-context runtime)
                 (subagent-runtime-services runtime)
                 parent-session-id signal))

(defun subagent-runtime-list-descendants (runtime root-session-id &optional signal)
  "Enumerate ROOT-SESSION-ID's complete session-backed subagent tree, as a list.

Stable pre-order from one live-preferred corpus, without loading or resuming an
Agent.  Ordinary sessions and one-shot children remain traversal nodes so
continuable descendants below them are discovered; each answer adds its durable
`:PARENT-ID' and root-relative `:DEPTH'.  Signals under the same conditions as
SUBAGENT-RUNTIME-LIST-CHILDREN."
  (list-descendants (subagent-runtime-context runtime)
                  (subagent-runtime-services runtime)
                  root-session-id signal))

;;; ---------------------------------------------------------------------------
;;; The control surface
;;; ---------------------------------------------------------------------------

(defun %prompt-control-payload (request)
  "Project REQUEST onto the wire object the control schema is written against.

`validate-control-request' is reached from the Remote boundary with a decoded
JSON object and reads its members by their wire names, and the port has no RPC
layer.  A caller therefore passes the typed request plist and this projection is
exactly what the wire would have carried: the two durable ids, the delivery
discriminator, and the caller-minted request identity."
  (list "requestId" (getf request :request-id)
        "parentSessionId" (getf request :parent-session-id)
        "childSessionId" (getf request :child-session-id)
        "mode" (getf request :mode)
        "delivery" (getf request :delivery)))

(defun %prompt-content (runtime request)
  "Admit one prompt's content, replacing uploaded images with durable references.

A text-only prompt passes through unchanged.  Anything else reaches the
attachment store, and an absent store refuses before delivery, so a child inbox
only ever accepts Host-persisted attachments."
  (let ((content (getf request :content)))
    (if (every (lambda (part) (eq (content-block-type part) :text)) content)
        (map 'vector
             (lambda (part) (list :type :text :text (content-block-text part)))
             content)
        (let ((attachments
                (subagent-services-attachments (subagent-runtime-services runtime))))
          (unless attachments
            (error 'subagent-error
                   :code :attachment-unavailable
                   :message "subagent image prompt requires an attachment store"))
          (attachment-store-admit-prompt-content attachments content)))))

(defun subagent-runtime-remote-export-list (runtime parent-session-id signal)
  "The remote face of SUBAGENT-RUNTIME-LIST-CHILDREN for one browser.

The durable listing plus live Agent activity and the delivery-time parent
availability hint; availability is a hint and PROMPT performs the authoritative
check.  Named apart from the provider-name LIST, which owns that member.

Signals CONTROL-REQUEST-ERROR for an empty parent id, and
CONTROL-REFUSAL-ERROR with `gateway/cancelled' for an aborted read,
`subagent/projections-unavailable' when the deployment has no projection
registry, or `gateway/internal' otherwise."
  (validate-control-request :subagent.list (list "parentSessionId" parent-session-id))
  (handler-case
      (catalog-view (subagent-services-agents (subagent-runtime-services runtime))
                    parent-session-id
                    (list-children (subagent-runtime-context runtime)
                                   (subagent-runtime-services runtime)
                                   parent-session-id signal))
    (error (condition)
      (reject-catalog-read condition signal))))

(defun subagent-runtime-prompt (runtime request signal)
  "Deliver one browser-authored message to a continuable child.

Delivery runs through the exact live direct parent, retaining the caller-minted
request identity and the validated browser zone on the accepted message.  Success
identifies the message the child's inbox accepted; later execution is independent
of this call.  Queue delivery targets a later turn and steer delivery the nearest
step.  Image parts are admitted and persisted through the attachment store before
delivery, and the child's model must accept image input.

Answers `(:MESSAGE-ID …)'.  Signals CONTROL-REQUEST-ERROR for a malformed
request and CONTROL-REFUSAL-ERROR for every admission failure."
  (let ((parent-session-id (getf request :parent-session-id))
        (child-session-id (getf request :child-session-id))
        (client-time-zone (getf request :client-time-zone)))
    (validate-control-request :subagent.prompt (%prompt-control-payload request))
    (let ((canonical-time-zone
            (and client-time-zone (%canonical-client-time-zone client-time-zone))))
      (when (and client-time-zone (null canonical-time-zone))
        (error 'control-refusal-error
               :code "subagent/invalid-time-zone"
               :message "clientTimeZone must be UTC or a valid IANA Area/Location name"
               :details (list :value client-time-zone)))
      (let ((agents (subagent-services-agents (subagent-runtime-services runtime))))
        (let ((parent (and agents (agent-registry-get agents parent-session-id))))
          (unless parent
            (error 'control-refusal-error
                   :code "subagent/parent-unavailable"
                   :message (format nil "parent session \"~a\" is not live"
                                    parent-session-id)
                   :details (list :parent-session-id parent-session-id)))
          (let ((source (append (list :kind :user :rpc-id (getf request :request-id))
                                (when canonical-time-zone
                                  (list :client-time-zone canonical-time-zone)))))
            (handler-case
                (list :message-id
                      (subagent-runtime-deliver-prompt
                       runtime parent child-session-id
                       (%prompt-content runtime request)
                       source signal (getf request :delivery)))
              (error (condition)
                (reject-prompt condition child-session-id signal)))))))))

(defun subagent-runtime-interrupt-by-parent (runtime child-session-id
                                             parent-session-id mode)
  "The remote face of SUBAGENT-RUNTIME-INTERRUPT under one durable parent address.

No catalog, history, persistence, or parent Agent lookup runs: the core primitive
alone authorizes the address against the live Activation, which is what keeps a
live child interruptible while its parent Agent is offline.  Absent, idle, and
already-completed targets are accepted no-ops there.

Answers `(:ACCEPTED t)', an acknowledgement that the cancel signal was admitted
rather than that the target is quiescent.  Signals CONTROL-REQUEST-ERROR for an
invalid payload and CONTROL-REFUSAL-ERROR with `subagent/unauthorized' when the
address does not own the live target, or `gateway/internal' otherwise."
  (validate-control-request :subagent.interrupt
                            (list "childSessionId" child-session-id
                                  "parentSessionId" parent-session-id
                                  "mode" mode))
  (handler-case
      (subagent-runtime-interrupt runtime child-session-id
                                  (list :kind :user
                                        :parent-session-id parent-session-id))
    (error (condition)
      (if (and (typep condition 'subagent-error)
               (eq (subagent-error-code condition) :unauthorized))
          (error 'control-refusal-error
                 :code "subagent/unauthorized"
                 :message "subagent does not belong to this parent"
                 :details (list :child-session-id child-session-id)
                 :cause condition)
          (error 'control-refusal-error
                 :code "gateway/internal"
                 :message "subagent interrupt failed"
                 :details +empty-object+
                 :cause condition))))
  (list :accepted t))

;;; ---------------------------------------------------------------------------
;;; The settings-derived delegation policy
;;; ---------------------------------------------------------------------------

(defun subagent-runtime-resolve-max-depth (runtime &optional configured)
  "Resolve a delegation tool's depth policy against the current user setting.

CONFIGURED is the tool's explicit limit, or `:PROVIDER-MANAGED' for external
delegation.  Answers the numeric limit, or NIL when the provider owns depth
enforcement."
  (if (eq configured :provider-managed)
      nil
      (or configured (subagent-runtime-max-depth runtime))))
