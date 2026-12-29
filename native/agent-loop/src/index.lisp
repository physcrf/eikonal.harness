;;;; index.lisp --- the concrete native service: factory, publication, ordered teardown
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop (src/index.ts).
;;;;
;;;; Owns the deployment an agent loop needs: the two host projections, the
;;;; settings section that caps tool-call parallelism, the factory the agent
;;;; registry consults, the configured agents a composition array starts, and the
;;;; one reverse teardown every live handle shares.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The class is a DEFINE-SERVICE class
;;;;     `export default class AgentLoop extends Service', its `static Config',
;;;;     its `static inject', and `super(ctx, "agentLoop")' are one native service:
;;;;     CONFIGURATION is validated at construction, the six deployments are
;;;;     constructor arguments rather than an inject list, and the row's `:provide'
;;;;     entry maps the instance onto the consumer-visible key.  ACTIVATE owns every
;;;;     registration and keeps every disposer; DEACTIVATE runs them in reverse.
;;;;     ;;;;   PERSISTENCE and SETTINGS are constructor arguments
;;;;     Both were opportunistic injections in the source.  Here the composition
;;;;     states whether it mounts them, so a configured resume runs when the loop
;;;;     is constructed and a deployment without a backend fails loud instead of
;;;;     waiting for a service that may never arrive.
;;;;
;;;;   Nothing is awaited, so four pieces have no counterpart
;;;;     `FactoryOwnership.startupTasks', `waitWhileActive', `raceAbort', and
;;;;     `raceAbortCall' all exist to bound work that outlives the call which
;;;;     began it.  Nothing here outlives its call: CREATE and RESUME finish
;;;;     before they return, so no continuation can be raced against a teardown
;;;;     and no startup job can still be in flight when the factory unloads.
;;;;     What remains of those four is the two observations they carry — a signal
;;;;     that aborted before the operation refuses it outright, and a reverse
;;;;     teardown collects its failures instead of stopping at the first.
;;;;
;;;;   A deferred disposal replaces `await publication.promise'
;;;;     `DISPOSE' awaits an in-flight publication so a creation listener that
;;;;     tears its own agent down runs the reverse teardown after that dispatch
;;;;     unwinds.  A synchronous port cannot await the dispatch it is inside, so
;;;;     the disposal is DEFERRED instead: the request is recorded and the
;;;;     publication's own cleanup runs it.  EIKONAL.HARNESS.CORE.AGENT's registry defers a
;;;;     detach the same way, and for the same reason.
;;;;
;;;;   The driver's quiescence is not awaited either
;;;;     `machine.cancel(…); await machine.whenIdle()' has one arm here: the
;;;;     cancel.  A synchronous driver is idle or inside the caller's own stack,
;;;;     so a disposal triggered from inside a turn unwinds the scope while that
;;;;     turn is still unwinding, and the turn's own closing events are what the
;;;;     handle close then drains.
;;;;
;;;;   The configured agents start inside the constructor
;;;;     The original kickstarts them with fire-and-forget continuations, which a
;;;;     synchronous constructor cannot schedule: there is no later moment at
;;;;     which they could begin.  They are therefore started inline, after every
;;;;     registration the original also completes first, and a failure is
;;;;     reported through the same `agent-loop/config-start-failed' path.
;;;;
;;;;   `waitForDrainingConfiguredIdentity' observes nothing
;;;;     It waits for a same-id lifecycle that is draining, and nothing drains
;;;;     synchronously.  A live occupant is a collision the create or resume
;;;;     below surfaces itself, which is what the original says of a healthy one.
;;;;
;;;;   `AgentSetupCommit' is a thunk
;;;;     `setup' may answer a commit whose `commit()' runs at the publication
;;;;     boundary.  A Common Lisp port carries one callable instead of an object
;;;;     with one method, so a setup answers the thunk itself.
;;;;
;;;;   The launcher identity map is an EQUAL hash table
;;;;     `ConfiguredAgentIdentities' is a record keyed by a configured agent's
;;;;     `id', which is an arbitrary string rather than a field name, so it is an
;;;;     EQUAL hash table — the spelling EIKONAL.HARNESS.CORE.AGENT and EIKONAL.HARNESS.CORE.SESSION
;;;;     already use for their own id-keyed stores.
;;;;
;;;;   `randomUUID' is EIKONAL.HARNESS.UTIL.CRYPTO's
;;;;     The fresh configured-agent identity is `<config-id>-session-<uuid>', as
;;;;     upstream spells it, with this port's uuid source.

(in-package #:eikonal.harness.native.agent-loop)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

;; The consumer-visible key lives here now: the row's `:provide' alist maps
;; the service's own name, :AGENT-LOOP-SERVICE, onto this symbol, and every
;; consumer imports it from this package.  The window and the launcher's property
;; key are this module's own for the same reason — it is their only definition,
;; so a second package spelling them would intern a second object.

(alexandria:define-constant +agent-loop-service-name+ 'agent-loop-service
  :test #'eq
  :documentation
  "The name this service is provided under, as a context key.

The service's DEFINE-SERVICE name is the keyword :AGENT-LOOP-SERVICE; the row's
`:provide' entry maps that name onto this symbol.  A context resolves a service
by whatever key it was provided under, and EQUAL keeps a symbol and a string
apart.")

(alexandria:define-constant +agent-loop-settings-namespace+ "agent-loop"
  :test #'equalp
  :documentation "The settings namespace this service's section is stored under.")

(defconstant +configured-agent-identities-key+ 'configured-agent-identities
  "The context property a launcher sets to fix configured agents' identities.

Set before any loader entry mounts, with `context-provide'.  A launcher owns
identity because only it knows whether a session already exists, while a
configuration row keeps the model route as ordinary patchable config.")

(alexandria:define-constant +inactive-fiber-states+ '(:unloading :disposed :failed)
  :test #'equalp
  :documentation "Fiber states that cannot own or serve a new lifecycle.")

(defconstant +max-safe-integer+ 9007199254740991
  "The largest integer JavaScript carries exactly, as the original's Number field.

Defined here as every other package defines it: EIKONAL.HARNESS.LLM.LLM keeps its own
internal, so this is the same constant spelled where it is read.")

;;; ---------------------------------------------------------------------------
;;; Schemas
;;; ---------------------------------------------------------------------------

(defparameter +configured-agent-schema+
  (schema-object
   (list :id (schema-required (schema-string))
         :session-id (schema-min (schema-string) 1)
         :provider (schema-string)
         :model (schema-string)
         :reasoning-effort (schema-min (schema-string) 1)
         :max-tokens
         (schema-max
          (schema-min (schema-step (schema-number) 1) 1)
          +max-safe-integer+)
         :cwd (schema-string)
         :resume-session-id (schema-string)))
  "One declarative agent entry: a stable config label and an optional identity.

Only the label is required, because every other field a row may state is a
patchable part of the route or of the session it names.")

(defconfig agent-loop-settings
  ((max-parallel-tool-calls
    :type :number
    :default 10
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 1)
             +default-max-parallel-tool-calls+)
    :documentation "The parallelism cap a scheduler reads on every decision.")
   (agents
    :type t
    :default #()
    :schema (schema-default
             (schema-array +configured-agent-schema+)
             #())
    :documentation "The agents to start at boot; empty is the shipped default.")
   (dispatch-timeout-seconds
    :type :number
    :default 620
    :schema (schema-default
             (schema-min (schema-number) 1)
             *dispatch-timeout-seconds*)
    :documentation "How long one parallel tool group waits before it gives up.")))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION, signalling the framework's validation condition.

CONFIGURATION is the AGENT-LOOP-SETTINGS object the composition built; a raw
plist is accepted for a direct caller.  Construction calls this before any
registration exists, so an unusable deployment leaves no half-mounted service
behind."
  (let ((config (if (typep configuration 'agent-loop-settings)
                    (list :max-parallel-tool-calls
                          (agent-loop-settings-max-parallel-tool-calls configuration)
                          :agents (agent-loop-settings-agents configuration)
                          :dispatch-timeout-seconds
                          (agent-loop-settings-dispatch-timeout-seconds configuration))
                    (or configuration '()))))
    (multiple-value-bind (validated issues)
        (schema-validate agent-loop-settings-native-schema config)
      (when issues
        (error 'validation-error :issues issues))
      validated)))

(defparameter +settings-schema+
  (schema-object
   (list :max-parallel-tool-calls
         (schema-default
          (schema-min (schema-step (schema-number) 1) 1)
          +default-max-parallel-tool-calls+)
         :dispatch-timeout-seconds
         (schema-default
          (schema-min (schema-number) 1)
          *dispatch-timeout-seconds*)))
  "The agent-loop fields a user owns.

Deliberately a strict subset of the plugin configuration: `agents' is a boot-time
composition array consumed once when the service starts, so a stored change could
only look like it had an effect.")

;;; ---------------------------------------------------------------------------
;;; Factory-level ownership
;;; ---------------------------------------------------------------------------

(defstruct (factory-ownership (:constructor %make-factory-ownership (fiber)))
  "Factory-level ownership: live agent teardowns plus the teardown signal.

ACCEPTING is the flag a factory teardown clears first, so a lifecycle that began
before it refuses to publish after it.  TEARDOWN is the signal every piece of live
setup fuses, and LIVE holds one memoized teardown per tracked agent.

The original also tracks config startup jobs and the `inactive' promise a waiting
caller shares; neither has a counterpart, because no startup job survives its own
call — see the file header."
  (fiber nil)
  (accepting t)
  (teardown (make-abort-signal))
  (live '()))

(defun factory-ownership-signal (ownership)
  "The signal OWNERSHIP aborts when its factory begins to unload."
  (factory-ownership-teardown ownership))

(defun factory-ownership-active-p (ownership)
  "Whether OWNERSHIP can still own or serve a new lifecycle."
  (and (factory-ownership-accepting ownership)
       (not (member (host:fiber-state (factory-ownership-fiber ownership))
                    +inactive-fiber-states+))))

(defun factory-ownership-track (ownership dispose)
  "Track one live agent's shared DISPOSE until it has run, and answer its forget.

The answer drops DISPOSE from the tracked set, which the teardown calls once it
has run so a later factory dispose does not run it twice."
  (push dispose (factory-ownership-live ownership))
  (lambda ()
    (setf (factory-ownership-live ownership)
          (delete dispose (factory-ownership-live ownership) :test #'eq))
    nil))

(defun factory-ownership-dispose (ownership)
  "Begin factory teardown and run every tracked agent teardown.

The abort reason is the `agent loop is not active' refusal the original aborts
with, so a caller mid-setup observes that rather than its own cancellation.

Failures are collected, never swallowed: every tracked teardown runs to
quiescence, then the first failure is re-signalled — or one aggregate naming them
all, when there is more than one.  That is what `Promise.all' over the same set
buys, since it starts every entry before it can reject."
  (setf (factory-ownership-accepting ownership) nil)
  (abort-signal-abort (factory-ownership-teardown ownership)
                      (make-condition 'inactive-agent-loop-error))
  (let ((failures '()))
    (dolist (dispose (factory-ownership-live ownership))
      (handler-case (funcall dispose)
        (error (condition) (push condition failures))))
    (cond ((null failures) nil)
          ((null (cdr failures)) (error (car failures)))
          (t (error 'host:aggregate-error :errors (nreverse failures))))))

;;; ---------------------------------------------------------------------------
;;; Small readers
;;; ---------------------------------------------------------------------------

(defun %resolve-max-parallel-tool-calls (value)
  "VALUE as the deployment-wide scheduler cap, or the default when absent.

Signals when VALUE cannot be a cap.  The rule belongs here rather than in either
schema, because a direct construction bypasses both of them."
  (let ((cap (or value +default-max-parallel-tool-calls+)))
    (unless (and (integerp cap) (plusp cap))
      (error 'invalid-tool-call-cap-error :value cap))
    cap))

(defun %assert-agent-options (options)
  "Reject an output-token cap that cannot be represented exactly on the wire.

A ratio, a float, a non-positive count, and a count past the safe-integer range
all reach a provider as something other than what the caller wrote."
  (let ((max-tokens (getf options :max-tokens)))
    (when (and max-tokens
               (not (and (integerp max-tokens)
                         (plusp max-tokens)
                         (<= max-tokens +max-safe-integer+))))
      (error 'invalid-max-tokens-error :value max-tokens)))
  (values))

(defun %creation-abort-reason (signal id)
  "The condition to refuse or abort with for SIGNAL's reason, naming ID.

An abort reason that is already a condition is handed back as it stands; anything
else — including no reason at all — becomes a named creation-abort failure, which
is what the original's `toAbortError' builds."
  (let ((reason (abort-signal-reason signal)))
    (if (typep reason 'condition)
        reason
        (make-condition 'simple-error
                        :format-control "agent ~s creation aborted~@[: ~a~]"
                        :format-arguments (list id (and reason (princ-to-string reason)))))))

(defun %stated-p (plist key)
  "Whether PLIST states KEY at all, which an absent key and a NIL value differ on."
  (loop for (stated) on plist by #'cddr
        thereis (eq stated key)))

(defun %configured-agent-identities (ctx)
  "The launcher-selected identities CTX carries, or NIL when it names none.

Read from the reflection store, which answers NIL for a property nothing
provided — the closest the port has to the original's optional read."
  (host:context-service ctx +configured-agent-identities-key+ :errorp nil))

(defun %without-keys (plist keys)
  "PLIST without any of KEYS, in order."
  (loop for (key value) on plist by #'cddr
        unless (member key keys)
          append (list key value)))

(defun %apply-launcher-identities (agents identities)
  "AGENTS with the launcher's IDENTITIES applied over their own.

Both identity keys are replaced for every entry the launcher named, so a
config-supplied identity can never survive alongside a launcher-supplied one."
  (if (null identities)
      agents
      (map 'vector
           (lambda (entry)
             (let ((identity (gethash (getf entry :id) identities)))
               (if (null identity)
                   entry
                   (let ((rest (%without-keys entry '(:session-id :resume-session-id)))
                         (id (getf identity :id)))
                     (if (getf identity :resume)
                         (append rest (list :resume-session-id id))
                         (append rest (list :session-id id)))))))
           agents)))

(defun %validate-configured-agents (agents)
  "Reject self-contained identity conflicts before any configured agent starts.

A row may not state both identities, and two rows may not name one exact session
identity: either would make the second one's publication a collision whose cause
is the configuration rather than a live occupant."
  (let ((exact (make-hash-table :test #'equal)))
    (loop for entry across agents
          for id = (getf entry :id)
          for session-id = (getf entry :session-id)
          for resume-session-id = (getf entry :resume-session-id)
          for has-resume = (and resume-session-id (not (string= resume-session-id "")))
          do (when (and session-id has-resume)
               (error 'conflicting-agent-identity-error :id id))
             (let ((identity (if has-resume resume-session-id session-id)))
               (unless (null identity)
                 (let ((first (gethash identity exact)))
                   (when first
                     (error 'duplicate-agent-identity-error
                            :first first :id id :identity identity))
                   (setf (gethash identity exact) id))))))
  (values))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service agent-loop-service
    (:requires
     (list eikonal.harness.native.agent:+agents-service-name+
           eikonal.harness.native.session:+sessions-service-name+
           eikonal.harness.native.tools:+tool-runtime-service-name+
           eikonal.harness.native.system-prompt:+system-prompt-service-name+
           eikonal.harness.native.session-projection:+session-projections-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "The concrete agent factory and driver service.

Registers itself as the `agents' factory, so a create or resume reaches the driver
through the registry rather than through this class.  Every deployment the loop is
built on is a constructor argument — CONTEXT is the registration context, AGENTS
the agent registry the factory is published to, SESSIONS the session store,
TOOL-RUNTIME the tool registry, SYSTEM-PROMPT the prompt registry, PROJECTIONS the
session-projection registry, and SETTINGS, PERSISTENCE the two optional services —

CONFIGURATION is the row's own composition entry, validated here at construction.
ACTIVATE registers the inbox projection, the factory, the two route prompt
variables, and the settings section, keeping every disposer; DEACTIVATE runs them
in reverse.  The dispatch pool and the factory ownership are service-owned state,
torn down by the two disposers ACTIVATE records first.")
  ;; The registration context; owners of every effect the loop installs.
  ((context :initarg :context
            :initarg :ctx
            :reader agent-loop-service-context)
   (configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor agent-loop-service-configuration)
   (agents :initarg :agents
           :reader agent-loop-service-agents)
   (sessions :initarg :sessions
             :reader agent-loop-service-sessions)
   (tool-runtime :initarg :tool-runtime
                 :initarg :tools
                 :reader agent-loop-service-tool-runtime)
   (system-prompt :initarg :system-prompt
                  :initarg :prompt
                  :reader agent-loop-service-system-prompt)
   (projections :initarg :projections
                :reader agent-loop-service-projections)
   (settings :initarg :settings
             :initform nil
             :reader agent-loop-service-settings)
   (persistence :initarg :persistence
                :initform nil
                :reader agent-loop-service-persistence)
   ;; The validated configuration, the live cap source, and the two owners
   ;; ACTIVATE tears down; DISPOSERS is newest-first.
   (resolved :initform nil :accessor %resolved-config)
   (cap-source :initform nil :accessor %cap-source)
   (ownership :initform nil :accessor %ownership)
   (dispatch-pool :initform nil :accessor %dispatch-pool)
   (runtime-ctx :initform nil :accessor %runtime-ctx)))

(defun %live-cap (service)
  "The parallelism cap SERVICE currently owns.

Read through the settings source on every scheduler decision, which is what the
original's own getter does: a committed settings change caps the next tool group
without disturbing the one in flight.  The source answers the whole section, so the
field is read here rather than where the source is installed."
  (agent-loop-settings-max-parallel-tool-calls
   (make-agent-loop-settings (funcall (%cap-source service)))))

(defun agent-loop-config (service)
  "SERVICE's validated configuration, with the live parallelism cap in place.

The answer is the wire plist callers already compare; the stored value is typed."
  (let ((settings (%resolved-config service)))
    (list :max-parallel-tool-calls (%live-cap service)
          :dispatch-timeout-seconds
          (agent-loop-settings-dispatch-timeout-seconds settings)
          :agents (agent-loop-settings-agents settings))))

(defmethod initialize-instance :after ((service agent-loop-service) &key &allow-other-keys)
  "Validate the configuration and build the service-owned pool and ownership.

Nothing is registered here: ACTIVATE owns every registration so a rejected
construction leaves no projection unit, no factory, and no settings section
behind."
  (let* ((ctx (agent-loop-service-context service))
         (declared (make-agent-loop-settings
                    (resolve-configuration
                     (or (agent-loop-service-configuration service) '()))))
         (entry (list :max-parallel-tool-calls
                      (%resolve-max-parallel-tool-calls
                       (agent-loop-settings-max-parallel-tool-calls declared))
                      :dispatch-timeout-seconds
                      (or (agent-loop-settings-dispatch-timeout-seconds declared)
                          *dispatch-timeout-seconds*))))
    (unless ctx
      (error "native agent loop requires :CONTEXT as a constructor argument"))
    (setf (agent-loop-service-configuration service)
          (list :max-parallel-tool-calls (getf entry :max-parallel-tool-calls)
                :dispatch-timeout-seconds (getf entry :dispatch-timeout-seconds)
                :agents (agent-loop-settings-agents declared))
          (%cap-source service) (lambda () entry)
          (%resolved-config service)
          (make-agent-loop-settings
           (list :max-parallel-tool-calls (getf entry :max-parallel-tool-calls)
                 :dispatch-timeout-seconds (getf entry :dispatch-timeout-seconds)
                 :agents (%apply-launcher-identities
                          (agent-loop-settings-agents declared)
                          (%configured-agent-identities ctx))))
          ;; One pool for the service, read through the live cap.  The kernel behind
          ;; it is built on the first concurrent group, so an agent loop that never
          ;; runs a parallel-safe tool never starts a worker, and the pool outlives
          ;; every agent the factory builds from it.
          (%dispatch-pool service)
          (make-dispatch-pool
           :limit (lambda () (%live-cap service))
           :timeout (lambda () (getf entry :dispatch-timeout-seconds)))
          (%runtime-ctx service) ctx
          (%ownership service) (%make-factory-ownership (host:context-fiber ctx)))
    (%validate-configured-agents (agent-loop-settings-agents (%resolved-config service)))
    (values)))

(defun %install-settings-section (service)
  "Install SERVICE's settings section, or answer NIL without a provider.

The injection waits for `settings' in the loop's own context and installs the
section through the provider instance the composition supplied; no service is
resolved from the tree.  Answers the injection fiber, whose disposal withdraws the
section and re-seeds the composition entry when the provider detaches."
  (let ((settings (agent-loop-service-settings service)))
    (when settings
      (let ((ctx (agent-loop-service-context service))
            (entry (list :max-parallel-tool-calls
                         (agent-loop-settings-max-parallel-tool-calls
                          (%resolved-config service))
                         :dispatch-timeout-seconds
                         (agent-loop-settings-dispatch-timeout-seconds
                          (%resolved-config service)))))
        (host:context-inject
         ctx (list 'eikonal.harness.native.settings:settings)
         (lambda (settings-ctx settings-config)
           (declare (ignore settings-config))
           (settings-install-section
            settings settings-ctx +agent-loop-settings-namespace+ +settings-schema+ entry
            (list
             ;; The schema admits any integer above zero;
             ;; RESOLVE-MAX-PARALLEL-TOOL-CALLS owns the whole rule, so refusing here
             ;; keeps the running scheduler on its last good cap instead of failing
             ;; at the next tool group.
             :validate (lambda (value)
                         (%resolve-max-parallel-tool-calls
                          (getf value :max-parallel-tool-calls))
                         (values))
             :set-source (lambda (source) (setf (%cap-source service) source))
             ;; Nothing is derived from the cap: the accessor above is the only reader.
             :on-change (lambda () nil))
            :owner ctx)))))))

(defmethod activate ((service agent-loop-service))
  "Register the loop's projection, factory, prompt variables, and settings section.

Every registration is recorded newest-first in the service's DISPOSERS, so
DEACTIVATE can run them in reverse and a failed activation rolls back exactly the
registrations that exist."
  (let ((ctx (agent-loop-service-context service))
        (agents (agent-loop-service-agents service))
        (sessions (agent-loop-service-sessions service))
        (tool-runtime (agent-loop-service-tool-runtime service))
        (projections (agent-loop-service-projections service))
        (prompt (agent-loop-service-system-prompt service)))
    (unless (and ctx agents sessions tool-runtime projections prompt)
      (error "native agent loop requires :CONTEXT, :AGENTS, :SESSIONS, :TOOL-RUNTIME, :PROJECTIONS, and :SYSTEM-PROMPT"))
    ;; The settings injection is the oldest registration, as the source's
    ;; constructor installs it before anything else.
    (let ((fiber (%install-settings-section service)))
      (when fiber
        (service-add-disposer service (lambda () (host:fiber-dispose fiber)))))
    ;; The inbox projection is registered before the factory effects, so the reverse
    ;; unwind withdraws the factory and the agents before the projection.
    (let ((handle (session-projection-registry-register
                   projections ctx +inbox-projection-definition+)))
      (setf *inbox-projection-handle* (cons projections handle))
      (service-add-disposer
       service
       (lambda () (projection-handle-dispose handle))))
    ;; Registered before the ownership disposer, so the reverse unwind tears the
    ;; agents down first and only then joins the workers their tools ran on.
    (service-add-disposer
     service
     (lambda () (dispatch-pool-dispose (%dispatch-pool service))))
    (service-add-disposer
     service
     (lambda () (factory-ownership-dispose (%ownership service))))
    (service-add-disposer
     service
     (agent-registry-set-factory agents ctx service))
    (service-add-disposer
     service
     (system-prompt-variable
      prompt ctx "provider"
      (lambda (context) (%agent-option context #'agent-options-provider))))
    (service-add-disposer
     service
     (system-prompt-variable
      prompt ctx "model"
      (lambda (context) (%agent-option context #'agent-options-model))))
    (%start-configured-agents service)
    (values)))

(defun %agent-option (context reader)
  "The agent's option CONTEXT names, read through READER.

`context.agent?.options.provider' answers nothing at all when no agent is part of
the assembly, which is what an optional prompt variable expects."
  (let ((agent (getf context :agent)))
    (when agent
      (funcall reader (agent-options agent)))))


(defun %start-configured-agents (service)
  "Start, or resume, every agent the configuration names.

A row with no resume identity is started now, with the injected persistence
backend deciding between restore-or-create and a plain create.  A row naming a
stored session resumes immediately through the injected backend; without one it is
reported as a contained startup failure, since a constructor argument cannot wait
for a service that is not part of the composition."
  (let ((ctx (%runtime-ctx service)))
    (loop for entry across (agent-loop-settings-agents (%resolved-config service))
          for id = (getf entry :id)
          for session-id = (getf entry :session-id)
          for cwd = (getf entry :cwd)
          for resume-session-id = (getf entry :resume-session-id)
          for options = (make-agent-options :provider (getf entry :provider)
                                            :model (getf entry :model)
                                            :reasoning-effort (getf entry :reasoning-effort)
                                            :max-tokens (getf entry :max-tokens))
          for meta = (when cwd (list :cwd cwd))
          do (if (or (null resume-session-id) (string= resume-session-id ""))
                 (let* ((configured-id (or session-id
                                           (format nil "~a-session-~a" id
                                                   (random-uuid))))
                        (persistence (and session-id
                                          (agent-loop-service-persistence service))))
                   (handler-case
                       (if (null persistence)
                           (agent-loop-create service configured-id options meta)
                           (%restore-or-create-configured service ctx persistence
                                                          configured-id options meta))
                     (error (condition)
                       (%report-configured-startup-failure service id "restore"
                                                           configured-id condition))))
                 ;; PERSISTENCE is a constructor argument here, so the resume runs
                 ;; now: a row naming a stored session without a backend fails
                 ;; through the same identity-bound report a failed restore uses,
                 ;; rather than waiting for a service that cannot arrive.
                 (let ((persistence (agent-loop-service-persistence service)))
                   (handler-case
                       (if (null persistence)
                           (error 'unconfigured-persistence-error)
                           (%resume-with service ctx persistence
                                         (list :resume-session-id resume-session-id
                                               :agent-options options)))
                     (error (condition)
                       (%report-configured-startup-failure
                        service id "resume" resume-session-id condition)))))
    (values))))

(defun %report-configured-startup-failure (service config-id action session-id error)
  "Report a contained declarative-start failure to identity-bound consumers.

A factory that is already unloading suppresses the report: the failure belongs to
a startup the teardown itself cancelled.  Every listener runs, and a throwing one
is logged rather than allowed to replace the failure being reported."
  (when (factory-ownership-active-p (%ownership service))
    (let ((ctx (%runtime-ctx service))
          (payload (list :session-id session-id :error error)))
      (host:logger-warn
       (host:context-logger ctx) "~a"
       (format nil "agent ~s: config-driven ~a of ~s failed: ~a"
               config-id action session-id (error-chain error)))
      (dolist (callback (host:events-dispatch (host:context-events ctx)
                                                 :emit 'agent-loop/config-start-failed
                                                 (list payload) ctx))
        (handler-case (funcall callback payload)
          (error (condition)
            (host:logger-warn
             (host:context-logger ctx) "~a"
             (format nil "agent ~s: config-start-failed listener threw: ~a"
                     config-id (error-chain condition))))))))
  (values))

;;; ---------------------------------------------------------------------------
;;; Preparing one agent
;;; ---------------------------------------------------------------------------

(defstruct (prepared-agent (:constructor %make-prepared-agent))
  "Prepared-but-unpublished agent resources sharing one memoized teardown.

AGENT is the driver, SIGNAL fuses caller cancellation with lifecycle teardown,
PUBLISH enters both registries and announces the agent, and DISPOSE is the
memoized reverse teardown."
  (agent nil)
  id
  signal
  source
  publish
  publish-agent
  dispose)

;;; ---------------------------------------------------------------------------
;;; The prepared lifecycle
;;; ---------------------------------------------------------------------------
;;;
;;; A prepared agent is not just a struct of answers: its teardown can run at any
;;; point between "the factory accepted this id" and "the agent is published",
;;; including from inside the publication dispatch.  The lifecycle object owns
;;; every resource and every fuse, so the rollback, the owner effect, and the
;;; factory tracker all call the same DISPOSE method instead of closing over a
;;; dozen mutable locals.

(defclass agent-lifecycle ()
  ((service :initarg :service :reader lifecycle-service)
   (owner-ctx :initarg :owner-ctx :reader lifecycle-owner-ctx)
   (id :initarg :id :reader lifecycle-id)
   (options :initarg :options :reader lifecycle-options)
   (session :initarg :session :reader lifecycle-session)
   (caller-signal :initarg :caller-signal :initform nil :reader lifecycle-caller-signal)
   (handle :initarg :handle :initform nil :reader lifecycle-handle)
   (parent-agent :initarg :parent-agent :initform nil :reader lifecycle-parent-agent)
   (loop-ctx :initarg :loop-ctx :reader lifecycle-loop-ctx)
   (ownership :initarg :ownership :reader lifecycle-ownership)
   (agents :initarg :agents :reader lifecycle-agents)
   ;; The three fuse sources and everything they can tear down.
   (abort :initarg :abort :reader lifecycle-abort)
   (machine :initform nil :accessor lifecycle-machine)
   (detach-session :initform nil :accessor lifecycle-detach-session)
   (detach-agent :initform nil :accessor lifecycle-detach-agent)
   (disposing :initform nil :accessor lifecycle-disposing)
   (untrack :initform nil :accessor lifecycle-untrack)
   (unfollow-owner :initform nil :accessor lifecycle-unfollow-owner)
   (publishing :initform nil :accessor lifecycle-publishing)
   (dispose-deferred :initform nil :accessor lifecycle-dispose-deferred)
   (unlisten-caller :initform nil :accessor lifecycle-unlisten-caller)
   (unlisten-factory :initform nil :accessor lifecycle-unlisten-factory)
   (prepared :initform nil :accessor lifecycle-prepared))
  (:documentation
   "One agent's in-flight setup and its memoized reverse teardown.

The immutable slots are the factory's arguments; the mutable ones are resources
as they come into existence.  Every teardown path — caller abort, factory
unload, owner fiber disposal, publish-time disposal, setup rollback — runs
LIFECYCLE-DISPOSE on this same object, so a failure halfway through setup leaves
exactly the resources that exist torn down."))

(defmethod lifecycle-on-caller-abort ((lifecycle agent-lifecycle) reason)
  "Fuse a caller cancellation into LIFECYCLE's teardown signal.

The reason is the signal's own, which %CREATION-ABORT-REASON spells with this
lifecycle's identity; the platform's abort argument is ignored."
  (declare (ignore reason))
  (abort-signal-abort (lifecycle-abort lifecycle)
                      (%creation-abort-reason (lifecycle-caller-signal lifecycle)
                                              (lifecycle-id lifecycle))))

(defmethod lifecycle-on-factory-teardown ((lifecycle agent-lifecycle) reason)
  "Fuse the factory's teardown into LIFECYCLE's signal."
  (declare (ignore reason))
  (abort-signal-abort
   (lifecycle-abort lifecycle)
   (abort-signal-reason (factory-ownership-signal (lifecycle-ownership lifecycle)))))

(defmethod lifecycle-assert-live ((lifecycle agent-lifecycle))
  "Refuse to continue once LIFECYCLE has been aborted."
  (when (abort-signal-aborted-p (lifecycle-abort lifecycle))
    (error (%creation-abort-reason (lifecycle-abort lifecycle)
                                   (lifecycle-id lifecycle)))))

(defmethod lifecycle-finish ((lifecycle agent-lifecycle) owner-triggered)
  "Close the handle, detach the registrations, and answer the failures.

OWNER-TRIGGERED suppresses the unfollow call: the owner effect is already
running, and unregistering it from inside itself is the case the original skips
too."
  (let ((failures '()))
    ;; The handle close drains the closing events durably before releasing the
    ;; write path; its error is retained.
    (when (lifecycle-handle lifecycle)
      (handler-case (session-handle-close (lifecycle-handle lifecycle))
        (error (condition) (push condition failures))))
    (unwind-protect
         (progn
           (when (lifecycle-detach-agent lifecycle)
             (funcall (lifecycle-detach-agent lifecycle)))
           (when (lifecycle-detach-session lifecycle)
             (funcall (lifecycle-detach-session lifecycle))))
      (when (lifecycle-untrack lifecycle)
        (funcall (lifecycle-untrack lifecycle)))
      (when (and (lifecycle-unfollow-owner lifecycle) (not owner-triggered))
        (funcall (lifecycle-unfollow-owner lifecycle))))
    failures))

(defmethod lifecycle-dispose ((lifecycle agent-lifecycle) &optional owner-triggered)
  "Reverse teardown: stop the machine, close the handle, unwind.

Idempotent.  A disposal that lands while publication is dispatching is deferred
to the publication's own unwind, the port's reading of `await
publication.promise'; a disposal that lands while a turn is still running parks
on the agent and runs when the phase returns to idle."
  (cond
    ((lifecycle-disposing lifecycle) nil)
    ((lifecycle-publishing lifecycle)
     (setf (lifecycle-dispose-deferred lifecycle) t)
     nil)
    (t
     (setf (lifecycle-disposing lifecycle) t)
     (abort-signal-abort
      (lifecycle-abort lifecycle)
      (make-condition 'simple-error
                      :format-control "agent ~s lifecycle disposed"
                      :format-arguments (list (lifecycle-id lifecycle))))
     (when (lifecycle-unlisten-caller lifecycle)
       (funcall (lifecycle-unlisten-caller lifecycle)))
     (when (lifecycle-unlisten-factory lifecycle)
       (funcall (lifecycle-unlisten-factory lifecycle)))
     ;; Teardown failures are collected, never swallowed: registry, scope, and
     ;; ownership cleanup always run to quiescence, then the memoized disposal
     ;; signals what failed.
     (let ((failures '()))
       (handler-case
           ;; Disposal IS a disposed-cause cancel.  New work sent after this
           ;; point is the sender's bug — the registries are about to drop the
           ;; agent, so nothing should still hold it.
           (when (lifecycle-machine lifecycle)
             (agent-cancel (lifecycle-machine lifecycle) (list :kind :disposed))
             (scope-dispose (%agent-scope (lifecycle-machine lifecycle))))
         (error (condition) (push condition failures)))
       ;; HN1.5: the agent's command thread stops after the command in flight
       ;; unwinds; work still queued is dropped.  Waiting is left to the parked
       ;; teardown below, so disposal never blocks on a running turn.
       (when (lifecycle-machine lifecycle)
         (stop-agent-runner (lifecycle-machine lifecycle) :wait nil))
       ;; A disposal that lands while the turn is still unwinding cannot close
       ;; the session yet: the turn's closing events are still to come.  The
       ;; teardown parks on the agent and runs when the phase returns to idle.
       (let ((finish (lambda () (lifecycle-finish lifecycle owner-triggered))))
         (if (and (lifecycle-machine lifecycle)
                  (not (agent-when-idle (lifecycle-machine lifecycle))))
             (progn
               (setf (%agent-pending-teardown (lifecycle-machine lifecycle))
                     (lambda ()
                       (let ((failures (funcall finish)))
                         (when failures
                           (let ((ctx (%agent-context (lifecycle-machine lifecycle))))
                             (when ctx
                               (host:logger-warn
                                (host:context-logger ctx) "~a"
                                (format nil "agent ~s disposal failed: ~a"
                                        (lifecycle-id lifecycle)
                                        (princ-to-string (car failures))))))))))
               nil)
             (let ((failures (funcall finish)))
               (cond ((null failures) nil)
                     ((null (cdr failures)) (error (car failures)))
                     (t (error 'host:aggregate-error
                               :errors (nreverse failures)))))))))))

(defmethod lifecycle-publish ((lifecycle agent-lifecycle) source)
  "Phase one: record SOURCE, enter the session store, and announce the session.

Setup runs after the creation dispatch.  A disposal raised from a creation
listener is deferred to this method's unwind, which is the port's reading of
`await publication.promise'."
  (setf (lifecycle-publishing lifecycle) t
        (prepared-agent-source (lifecycle-prepared lifecycle)) source)
  (unwind-protect
       (progn
         (lifecycle-assert-live lifecycle)
         (setf (lifecycle-detach-session lifecycle)
               (session-store-enter
                (agent-loop-service-sessions (lifecycle-service lifecycle))
                (agent-ctx (lifecycle-machine lifecycle))
                (lifecycle-session lifecycle)))
         (session-store-announce
          (agent-loop-service-sessions (lifecycle-service lifecycle))
          (lifecycle-session lifecycle))
         (lifecycle-assert-live lifecycle))
    (setf (lifecycle-publishing lifecycle) nil)
    (when (lifecycle-dispose-deferred lifecycle)
      (setf (lifecycle-dispose-deferred lifecycle) nil)
      (lifecycle-dispose lifecycle))))

(defmethod lifecycle-publish-agent ((lifecycle agent-lifecycle))
  "Phase two: enter the agent registry, announce, and answer the published handle.

A teardown that lands during setup must keep the agent out of the registry
entirely, so every entry is followed by an ASSERT-LIVE."
  (setf (lifecycle-publishing lifecycle) t)
  (unwind-protect
       (progn
         (lifecycle-assert-live lifecycle)
         (setf (lifecycle-detach-agent lifecycle)
               (agent-registry-enter (lifecycle-agents lifecycle)
                                     (lifecycle-machine lifecycle)
                                     (lifecycle-parent-agent lifecycle)))
         (lifecycle-assert-live lifecycle)
         (agent-registry-announce (lifecycle-agents lifecycle)
                                  (lifecycle-machine lifecycle)
                                  (prepared-agent-source (lifecycle-prepared lifecycle))
                                  (lifecycle-abort lifecycle))
         (lifecycle-assert-live lifecycle)
         (list :agent (lifecycle-machine lifecycle)
               :dispose (lambda () (lifecycle-dispose lifecycle))))
    (setf (lifecycle-publishing lifecycle) nil)
    (when (lifecycle-dispose-deferred lifecycle)
      (setf (lifecycle-dispose-deferred lifecycle) nil)
      (lifecycle-dispose lifecycle))))

(defmethod lifecycle-install-owner-effect ((lifecycle agent-lifecycle))
  "Create the driver and answer the owner fiber's two disposers.

The original yields this after the owner-disposal arm, and a generator effect
runs its disposers newest first.  That arm suspends on the publication promise,
so this one runs only once the disposal that arm began has finished — and by
then the disposal has already disposed the scope.  A synchronous port cannot
suspend, so the same ordering is stated in the first disposer: an in-flight or
already-deferred disposal owns the scope and this position is spent."
  (let ((service (lifecycle-service lifecycle)))
    (setf (lifecycle-machine lifecycle)
          (make-react-loop-agent (lifecycle-loop-ctx lifecycle)
                                 (lifecycle-id lifecycle)
                                 (lifecycle-options lifecycle)
                                 (lifecycle-session lifecycle)
                                 :pool (%dispatch-pool service)
                                 :agents (agent-loop-service-agents service)
                                 :projections (agent-loop-service-projections service)
                                 :tool-runtime (agent-loop-service-tool-runtime service)
                                 :system-prompt (agent-loop-service-system-prompt service))))
  (list
   (lambda ()
     (unless (or (lifecycle-disposing lifecycle)
                 (lifecycle-dispose-deferred lifecycle))
       (scope-raw-dispose (%agent-scope (lifecycle-machine lifecycle)))))
   (lambda ()
     ;; Owner disposal owns the same quiescence boundary.  Its teardown skips
     ;; unregistering this already-running owner effect from inside itself.
     (unless (lifecycle-disposing lifecycle)
       (abort-signal-abort
        (lifecycle-abort lifecycle)
        (make-condition 'simple-error
                        :format-control
                        "agent ~s setup aborted: owner disposed during setup"
                        :format-arguments (list (lifecycle-id lifecycle))))
       (lifecycle-dispose lifecycle t)))))

;;; ---------------------------------------------------------------------------
;;; Preparing
;;; ---------------------------------------------------------------------------

(defun %prepare (service owner-ctx id options session
                 &optional caller-signal handle parent-agent)
  "Construct the driver, scope, and one memoized teardown for a new agent.

The teardown is registered with the factory and the owner fiber BEFORE
publication, so a mid-setup unload rolls everything back; the signal fuses caller
cancellation with lifecycle teardown for the work in between."
  (%assert-agent-options options)
  (host:fiber-assert-active (host:context-fiber owner-ctx))
  (unless (factory-ownership-active-p (%ownership service))
    (error 'inactive-agent-loop-error))
  (when (and caller-signal (abort-signal-aborted-p caller-signal))
    (error (%creation-abort-reason caller-signal id)))
  (let* ((loop-ctx (%runtime-ctx service))
         (ownership (%ownership service))
         (agents (agent-loop-service-agents service))
         (lifecycle (make-instance 'agent-lifecycle
                                   :service service
                                   :owner-ctx owner-ctx
                                   :id id
                                   :options options
                                   :session session
                                   :caller-signal caller-signal
                                   :handle handle
                                   :parent-agent parent-agent
                                   :loop-ctx loop-ctx
                                   :ownership ownership
                                   :agents agents
                                   :abort (make-abort-signal)))
         (dispose (lambda () (lifecycle-dispose lifecycle))))
    ;; Deactivation fuses three owners, each with its own reason: the caller's
    ;; cancellation signal, the owner fiber's unload, and factory teardown.  The
    ;; listeners are registered BEFORE any resource exists, over the lifecycle
    ;; object, so an unload arriving while the scope is still minting finds a
    ;; working disposer instead of a leak.
    (setf (lifecycle-unlisten-caller lifecycle)
          (and caller-signal
               (abort-signal-listen
                caller-signal
                (lambda (reason) (lifecycle-on-caller-abort lifecycle reason))))
          (lifecycle-unlisten-factory lifecycle)
          (abort-signal-listen
           (factory-ownership-signal ownership)
           (lambda (reason) (lifecycle-on-factory-teardown lifecycle reason))))
    (let ((prepared (%make-prepared-agent :id id
                                          :signal (lifecycle-abort lifecycle)
                                          :dispose dispose)))
      (setf (lifecycle-prepared lifecycle) prepared
            (lifecycle-untrack lifecycle)
            (factory-ownership-track ownership dispose)
            (lifecycle-unfollow-owner lifecycle)
            (host:context-effect
             owner-ctx
             (lambda () (lifecycle-install-owner-effect lifecycle))
             (format nil "agentLoop.lifecycle(~a)" id)))
      (handler-case
          (progn
            (unless (lifecycle-machine lifecycle)
              (error 'missing-agent-driver-error :id id))
            (lifecycle-assert-live lifecycle)
            (setf (prepared-agent-agent prepared) (lifecycle-machine lifecycle)
                  (prepared-agent-publish prepared)
                  (lambda (source) (lifecycle-publish lifecycle source))
                  (prepared-agent-publish-agent prepared)
                  (lambda () (lifecycle-publish-agent lifecycle)))
            prepared)
        (error (condition)
          ;; Rollback swallows a disposal failure: the setup failure is primary.
          (handler-case (funcall dispose)
            (error () nil))
          (error condition))))))

;;; ---------------------------------------------------------------------------
;;; Creating and publishing
;;; ---------------------------------------------------------------------------

(defun %create-stored-session (service session)
  "Take SESSION's write ownership when a persistence backend is mounted.

Nothing is appended here: the constructor seed never re-emits through
`session/event', so it is stored at the publication commit point instead.  A
failed or cancelled validation then closes an unmaterialized handle and leaves no
stored residue, so the same id can be created again."
  (let ((persistence (agent-loop-service-persistence service)))
    (when persistence
      (list :handle (session-persistence-create
                     persistence (session-header session)
                     :inherited-event-count (session-inherited-event-count session))
            :stored-count 0))))

(defun %append-unstored-suffix (stored session)
  "Durably store the session events appended since STORED's cursor.

Pre-publication appends never re-emit through `session/event', so publication must
flush them through the handle before live events start routing into it."
  (when stored
    (let* ((cursor (getf stored :stored-count))
           (suffix (session-events session cursor nil :decode nil)))
      (when (plusp (length suffix))
        (session-handle-append (getf stored :handle) suffix))
      ;; Advance by what was stored, not to the session's next seq: an event
      ;; appended during the append stays unstored for the next flush.
      (setf (getf stored :stored-count) (+ cursor (length suffix)))))
  (values))

(defun %close-quietly (stored)
  "Release STORED's handle, ignoring a failure the caller cannot act on.

Used on the two rollback paths, where the setup failure is the primary error and a
failing close must not replace it."
  (when stored
    (handler-case (session-handle-close (getf stored :handle))
      (error () nil)))
  (values))

(defun agent-loop-create (service id &optional options meta &key setup)
  "Create an agent and session under one caller-supplied identity.

Owned by the service's own context, which is the path a configured agent takes.
When a persistence backend is mounted, the session's durable identity and any seed
are stored before publication.

SETUP, when stated, is called with the new Agent after its scope exists and before
it is published.  A deployment uses it to join a composition the Agent's own
context must carry into its first turn (the main Agent's preset binding); a
failure rolls the Agent back rather than leaving an unpublished one behind."
  (let* ((sessions (agent-loop-service-sessions service))
         (preparation (make-session-preparation
                       (session-store-prepare sessions id (list :meta meta)))))
    (unwind-protect
         (let* ((session (session-preparation-session preparation))
                (stored (%create-stored-session service session)))
           (let ((prepared
                   (handler-case
                       (%prepare service (%runtime-ctx service) id options
                                 session nil (and stored (getf stored :handle)))
                     (error (condition)
                       (%close-quietly stored)
                       (error condition)))))
             (getf (%initialize-agent
                    prepared
                    (lambda ()
                      (%append-unstored-suffix stored session)
                      (funcall (prepared-agent-publish prepared) :startup)
                      (when setup
                        (funcall setup (prepared-agent-agent prepared)))
                      (funcall (prepared-agent-publish-agent prepared))))
                   :agent)))
      (session-preparation-dispose preparation))))

(defun %initialize-agent (prepared initialize)
  "Run INITIALIZE inside one maintenance task, rolling PREPARED back on failure.

A maintenance task owns the agent for the whole window, so the driver is never
seen as a live idle agent while its scoped world is still being composed."
  (handler-case
      (agent-run-maintenance
       (prepared-agent-agent prepared)
       (lambda (signal)
         (declare (ignore signal))
         (handler-case (funcall initialize)
           (error (condition)
             ;; Teardown owns inbox cleanup and may already have removed its
             ;; projection.
             (agent-cancel (prepared-agent-agent prepared) (list :kind :disposed)
                           (list :keep-inbox t))
             (error condition)))))
    (error (condition)
      ;; Rollback swallows a disposal failure: the setup failure is primary.
      (handler-case (funcall (prepared-agent-dispose prepared))
        (error () nil))
      (error condition))))

(defun %setup-and-publish (service owner-ctx id preparation options setup signal source
                           &optional stored parent-agent)
  "Prepare one agent around a prepared session, run its setup, and publish it."
  (let ((session (session-preparation-session preparation)))
    (let ((prepared
            (handler-case
                (%prepare service owner-ctx id options session signal
                          (and stored (getf stored :handle)) parent-agent)
              (error (condition)
                (%close-quietly stored)
                (error condition)))))
      (%initialize-agent
       prepared
       (lambda ()
         ;; 0.2.1-rc.3 order: flush anything appended before publication, then
         ;; enter and announce the session, run setup, and finally publish the
         ;; agent.  The flush must precede ENTER: once the handle routes live
         ;; events, the same suffix would be buffered there and appended twice.
         (%append-unstored-suffix stored session)
         (funcall (prepared-agent-publish prepared) source)
         (let ((commit (and setup
                            (funcall setup (agent-ctx (prepared-agent-agent prepared))
                                     (prepared-agent-agent prepared)))))
           (when commit (funcall commit)))
         (funcall (prepared-agent-publish-agent prepared)))))))

(defmethod agent-factory-create-agent ((service agent-loop-service) owner-ctx options)
  "Create an owned agent on the caller-supplied session id in OPTIONS.

The caller's context structurally owns the lifecycle, so a preparation the caller
never reaches is released and a setup that fails rolls the transaction back."
  (let* ((ctx (%runtime-ctx service))
         (id (getf options :session-id))
         (preparation
           (make-session-preparation
            (session-store-prepare
             (agent-loop-service-sessions service)
             id
             (append (when (%stated-p options :seed) (list :seed (getf options :seed)))
                     (when (%stated-p options :meta) (list :meta (getf options :meta)))
                     (when (%stated-p options :inherited-event-count)
                       (list :inherited-event-count
                             (getf options :inherited-event-count))))))))
    ;; A signal that aborted before the store was reached refuses outright, so no
    ;; handle is ever taken; the release below then leaves nothing behind.
    (unwind-protect
         (progn
           (let ((signal (getf options :signal)))
             (when (and signal (abort-signal-aborted-p signal))
               (error (%creation-abort-reason signal id))))
           (%setup-and-publish service owner-ctx id preparation
                               (getf options :agent-options)
                               (getf options :setup) (getf options :signal)
                               :startup (%create-stored-session service
                                                                (session-preparation-session
                                                                 preparation))
                               (getf options :parent-agent)))
      (session-preparation-dispose preparation))))

(defmethod agent-factory-resume ((service agent-loop-service) owner-ctx options)
  "Resume an owned agent from the configured persistence service."
  (let ((persistence (agent-loop-service-persistence service)))
    (unless persistence
      (error 'unconfigured-persistence-error))
    (%resume-with service owner-ctx persistence options)))

(defun %resume-with (service owner-ctx persistence options)
  "Resume through an explicit PERSISTENCE handle, as a configured row does.

Write ownership is taken FIRST, which excludes a concurrent resume of the same id:
in this process a live agent's handle holds the claim."
  (let* ((id (getf options :resume-session-id))
         (ctx (%runtime-ctx service))
         (owner-abort (make-abort-signal))
         (unfollow-owner
           (host:context-effect
            owner-ctx
            (lambda ()
              (lambda ()
                (abort-signal-abort
                 owner-abort
                 (make-condition 'simple-error
                                 :format-control
                                 "agent ~s setup aborted: owner disposed during setup"
                                 :format-arguments (list id)))))
            (format nil "agentLoop.resume-load(~a)" id)))
         (fused (fuse-abort-signals (remove nil (list (getf options :signal) owner-abort
                                                      (factory-ownership-signal
                                                       (%ownership service))))))
         (handle nil)
         (stored nil)
         (preparation nil))
    (when (abort-signal-aborted-p fused)
      (error (%creation-abort-reason fused id)))
    (unwind-protect
         (progn
           (unwind-protect
                (progn
                  (setf handle (session-persistence-open persistence id :write :signal fused))
                  ;; Semantic crash repair is the agent layer's job: persistence
                  ;; hands back the physically valid log, and an interrupted final
                  ;; turn receives synthetic closers appended through the same
                  ;; handle as an ordinary batch.
                  (let* ((cold (session-handle-read handle :signal fused))
                         (persisted (getf cold :events))
                         (closers (interrupted-turn-closers persisted)))
                    (when (abort-signal-aborted-p fused)
                      (error (%creation-abort-reason fused id)))
                    (when (plusp (length closers))
                      ;; INTERRUPTED-TURN-CLOSERS answers a list, while an append
                      ;; batch is one JSON array: a list of event plists is read by
                      ;; the JSON snapshot as a malformed plist, not as a batch of
                      ;; objects.  (A crash tail with an open step therefore made
                      ;; every resume fail as "not losslessly JSON-serializable".)
                      ;; Coerce at the boundary: the closer builder stays a plain
                      ;; list for its callers and tests.
                      (session-handle-append handle (coerce closers 'vector)))
                    (setf preparation
                          (make-session-preparation
                           (session-store-prepare
                            (agent-loop-service-sessions service)
                            id
                            (list :seed (concatenate 'vector persisted closers)
                                  :meta (session-handle-header handle)
                                  :inherited-event-count
                                  (session-handle-inherited-event-count handle)
                                  :event-state (getf cold :event-state))))
                          stored (list :handle handle
                                       :stored-count (+ (length persisted) (length closers))))
                    (%append-unstored-suffix stored (session-preparation-session preparation))))
             (funcall unfollow-owner))
           (host:fiber-assert-active (host:context-fiber owner-ctx))
           (unless (factory-ownership-active-p (%ownership service))
             (error 'inactive-agent-loop-error))
           (let ((owned stored))
             ;; Ownership passes to SETUP-AND-PUBLISH, which closes it on failure.
             (setf handle nil)
             (%setup-and-publish service owner-ctx id preparation
                                 (getf options :agent-options)
                                 (getf options :setup) (getf options :signal)
                                 :resume owned (getf options :parent-agent))))
      (when preparation (session-preparation-dispose preparation))
      (when handle
        (handler-case (session-handle-close handle)
          (error () nil))))))

(defun %restore-or-create-configured (service owner-ctx persistence session-id options meta)
  "Restore a materialized exact config identity on remount, or create it fresh.

Only a genuinely absent stored session falls back to first creation: corruption,
ownership conflicts, and backend failures stay loud."
  (when (factory-ownership-active-p (%ownership service))
    (handler-case
        (progn (%resume-with service owner-ctx persistence
                             (list :resume-session-id session-id :agent-options options))
               nil)
      (session-persistence-not-found-error (condition)
        (declare (ignore condition))
        (when (factory-ownership-active-p (%ownership service))
          (agent-loop-create service session-id options meta))))))
