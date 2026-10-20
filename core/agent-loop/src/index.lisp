;;;; index.lisp --- the concrete plugin: factory, publication, ordered teardown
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
;;;;   The class is a DEFSERVICE
;;;;     `export default class AgentLoop extends Service', its `static Config',
;;;;     `static inject', and `super(ctx, 'agentLoop')' are one DEFSERVICE: the
;;;;     class name is the plugin, `:config' is the validator the framework runs,
;;;;     `:inject' is the six deployments the loop is built on, and `:provide' is
;;;;     the name the class registers under.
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

(in-package #:eikonal.harness.core.agent-loop)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(defconstant +agent-loop-service-name+ 'agent-loop
  "The name this plugin registers its service under, as a context key.

See EIKONAL.HARNESS.CORE.TOOLS's +TOOL-RUNTIME-SERVICE-NAME+ for why this is a symbol rather
than the original's string: a context resolves a service by whatever key it was
provided under, and EQUAL keeps a symbol and a string apart.")

(defparameter +agent-loop-settings-namespace+ "agent-loop"
  "The settings namespace this service's section is stored under.")

(defconstant +configured-agent-identities-key+ 'configured-agent-identities
  "The context property a launcher sets to fix configured agents' identities.

Set before any loader entry mounts, with `cordis:context-provide`.  A launcher owns
identity because only it knows whether a session already exists, while a
configuration row keeps the model route as ordinary patchable config.")

(defparameter +inactive-fiber-states+ '(:unloading :disposed :failed)
  "Fiber states that cannot own or serve a new lifecycle.")

(defconstant +max-safe-integer+ 9007199254740991
  "The largest integer JavaScript carries exactly, as the original's Number field.

Defined here as every other package defines it: EIKONAL.HARNESS.LLM.LLM keeps its own
internal, so this is the same constant spelled where it is read.")

;;; ---------------------------------------------------------------------------
;;; Schemas
;;; ---------------------------------------------------------------------------

(defparameter +configured-agent-schema+
  (schemastery:schema-object
   (list :id (schemastery:schema-required (schemastery:schema-string))
         :session-id (schemastery:schema-min (schemastery:schema-string) 1)
         :provider (schemastery:schema-string)
         :model (schemastery:schema-string)
         :reasoning-effort (schemastery:schema-min (schemastery:schema-string) 1)
         :max-tokens
         (schemastery:schema-max
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +max-safe-integer+)
         :cwd (schemastery:schema-string)
         :resume-session-id (schemastery:schema-string)))
  "One declarative agent entry: a stable config label and an optional identity.

Only the label is required, because every other field a row may state is a
patchable part of the route or of the session it names.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :max-parallel-tool-calls
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +default-max-parallel-tool-calls+)
         :agents
         (schemastery:schema-default (schemastery:schema-array +configured-agent-schema+)
                                     #())
         :dispatch-timeout-seconds
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-number) 1)
          *dispatch-timeout-seconds*)))
  "The plugin configuration: the parallelism cap and the agents to start.

The cap carries its default rather than an absent value because a scheduler reads
it on every decision; the agents array defaults to empty.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defparameter +settings-schema+
  (schemastery:schema-object
   (list :max-parallel-tool-calls
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +default-max-parallel-tool-calls+)
         :dispatch-timeout-seconds
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-number) 1)
          *dispatch-timeout-seconds*)))
  "The agent-loop fields a user owns.

Deliberately a strict subset of the plugin configuration: `agents' is a boot-time
composition array consumed once when the service starts, so a stored change could
only look like it had an effect.")

;;; ---------------------------------------------------------------------------
;;; The host projection of turn and step boundaries
;;; ---------------------------------------------------------------------------

(defun %nullable-natural-schema ()
  "Schema accepting a non-negative integer or NIL.

The original states `.nullable()' on the two sequence-number fields; schemastery
has no nullable builder, so the union spells the same two members.  This matters:
an unopened boundary holds NIL, and a schema that refused it would reject the
projection's own initial state on the first snapshot."
  (schemastery:schema-union
   (list (schemastery:schema-natural)
         (schemastery:schema-const nil))))

(defparameter +turn-boundary-state-schema+
  (schemastery:schema-object
   (list :open-turn-start-seq (%nullable-natural-schema)
         :last-step-start-seq (%nullable-natural-schema)
         :last-step-boundary (schemastery:schema-any)
         :last-turn (schemastery:schema-natural)))
  "The host projection's state: the open turn, the last step, and the last turn.

An unopened boundary is NIL, which the two nullable fields admit; a negative or
fractional sequence number is refused.")

(defun %turn-boundary-apply (state event)
  "The host fold: the open turn and the last step boundary STATE has reached."
  (let ((seq (event-seq event)))
    (case (event-type event)
      (:turn/start
       (list :open-turn-start-seq seq
             :last-step-start-seq (getf state :last-step-start-seq)
             :last-step-boundary (getf state :last-step-boundary)
             :last-turn (getf (event-data event) :turn)))
      (:turn/end
       (list :open-turn-start-seq nil
             :last-step-start-seq (getf state :last-step-start-seq)
             :last-step-boundary (getf state :last-step-boundary)
             :last-turn (getf state :last-turn)))
      (:step/start
       (list :open-turn-start-seq (getf state :open-turn-start-seq)
             :last-step-start-seq seq
             :last-step-boundary (list :kind :start :seq seq)
             :last-turn (getf state :last-turn)))
      (:step/end
       (list :open-turn-start-seq (getf state :open-turn-start-seq)
             :last-step-start-seq (getf state :last-step-start-seq)
             :last-step-boundary (list :kind :end :seq seq)
             :last-turn (getf state :last-turn)))
      (otherwise state))))

(defparameter +turn-boundary-projection-definition+
  (make-projection-definition
   :key "turnBoundary"
   :state-schema +turn-boundary-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :open-turn-start-seq nil
                 :last-step-start-seq nil
                 :last-step-boundary nil
                 :last-turn 0))
   :apply #'%turn-boundary-apply
   ;; The wire value is the fold state itself, as the inbox projection's is:
   ;; every field is a sequence number, a keyword-tagged boundary, or NIL.
   :wire-view-schema +turn-boundary-state-schema+
   :wire-view #'identity
   :state-version 2)
  "The host projection of agent turn and step boundaries.

A resumed session reads its last turn from here, so the state version is what
tells a stored log whether its boundary was folded the same way.")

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
       (not (member (cordis:fiber-state (factory-ownership-fiber ownership))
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
          (t (error 'cordis:aggregate-error :errors (nreverse failures))))))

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

(defun %optional-service (ctx name)
  "The service NAME as CTX reads it opportunistically, or NIL when none provides it.

The original reads these with `ctx.get(name)', which resolves through the isolate,
where a sibling plugin's service is visible from every context.  A lookup scoped to
the reading fiber chain would instead signal for a name nothing injected — and
would miss a sibling deployment besides — so the read goes to the reflection store,
which is the same reading EIKONAL.HARNESS.LLM.LLM's and
EIKONAL.HARNESS.CORE.AGENT-DEFAULT-MODEL's optional lookups make."
  (cordis:reflect-get (cordis:context-reflect ctx) ctx name))

(defun %configured-agent-identities (ctx)
  "The launcher-selected identities CTX carries, or NIL when it names none.

Read from the reflection store, which answers NIL for a property nothing
provided — the closest the port has to the original's optional read."
  (cordis:reflect-get (cordis:context-reflect ctx) ctx
                      +configured-agent-identities-key+))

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

(cordis:defservice agent-loop-service (cordis:service eikonal.harness.core.agent:agent-factory)
    ((resolved :initform nil :accessor %resolved-config)
     (cap-source :initform nil :accessor %cap-source)
     (ownership :initform nil :accessor %ownership)
     (dispatch-pool :initform nil :accessor %dispatch-pool)
     (runtime-ctx :initform nil :accessor %runtime-ctx))
  :config #'validate-config
  :provide +agent-loop-service-name+
  :inject (list +agents-service-name+
                +sessions-service-name+
                'eikonal.harness.llm.llm:llm
                +tool-runtime-service-name+
                +system-prompt-service-name+
                +session-projections-service-name+)
  :documentation
  "The concrete agent factory and driver service.

Registers itself as the `agents' factory, so a create or resume reaches the driver
through the registry rather than through this class.  The six declared
dependencies are the deployments the loop is built on, and every registration the
constructor makes unwinds with the fiber that carries it.")

(defun %live-cap (service)
  "The parallelism cap SERVICE currently owns.

Read through the settings source on every scheduler decision, which is what the
original's own getter does: a committed settings change caps the next tool group
without disturbing the one in flight.  The source answers the whole section, so the
field is read here rather than where the source is installed."
  (getf (funcall (%cap-source service)) :max-parallel-tool-calls))

(defun agent-loop-config (service)
  "SERVICE's validated configuration, with the live parallelism cap in place.

A shallow copy, so a caller cannot reach into the configuration the constructor
resolved."
  (let ((config (copy-list (%resolved-config service))))
    (setf (getf config :max-parallel-tool-calls) (%live-cap service))
    config))

(defmethod initialize-instance :after ((service agent-loop-service) &key &allow-other-keys)
  "Validate the configuration, register everything it owns, and start its agents."
  (let* ((ctx (cordis:service-ctx service))
         (declared (cordis:service-config service))
         (entry (list :max-parallel-tool-calls
                      (%resolve-max-parallel-tool-calls
                       (getf declared :max-parallel-tool-calls))
                      :dispatch-timeout-seconds
                      (or (getf declared :dispatch-timeout-seconds)
                          *dispatch-timeout-seconds*)))
         (agents (cordis:context-get ctx +agents-service-name+))
         (projections (cordis:context-get ctx +session-projections-service-name+))
         (prompt (cordis:context-get ctx +system-prompt-service-name+)))
    (setf (%cap-source service) (lambda () entry)
          (%resolved-config service)
          (list :max-parallel-tool-calls (getf entry :max-parallel-tool-calls)
                :dispatch-timeout-seconds (getf entry :dispatch-timeout-seconds)
                :agents (%apply-launcher-identities
                         (getf declared :agents)
                         (%configured-agent-identities ctx)))
          ;; One pool for the service, read through the live cap.  The kernel behind
          ;; it is built on the first concurrent group, so an agent loop that never
          ;; runs a parallel-safe tool never starts a worker, and the pool outlives
          ;; every agent the factory builds from it.
          (%dispatch-pool service)
          (make-dispatch-pool
           :limit (lambda () (%live-cap service))
           :timeout (lambda () (getf entry :dispatch-timeout-seconds)))
          (%runtime-ctx service) ctx
          (%ownership service) (%make-factory-ownership (cordis:context-fiber ctx)))
    (cordis:context-inject
     ctx (list 'settings)
     (lambda (settings-ctx settings-config)
       (declare (ignore settings-config))
       (settings-install-section
        (cordis:context-get settings-ctx 'settings)
        settings-ctx +agent-loop-settings-namespace+ +settings-schema+ entry
        (list
         ;; The schema admits any integer above zero; RESOLVE-MAX-PARALLEL-TOOL-CALLS
         ;; owns the whole rule, so refusing here keeps the running scheduler on
         ;; its last good cap instead of failing at the next tool group.
         :validate (lambda (value)
                     (%resolve-max-parallel-tool-calls
                      (getf value :max-parallel-tool-calls))
                     (values))
         :set-source (lambda (source) (setf (%cap-source service) source))
         ;; Nothing is derived from the cap: the accessor above is the only reader.
         :on-change (lambda () nil))
        :owner ctx)))
    (%validate-configured-agents (getf (%resolved-config service) :agents))
    ;; Register only after every configuration validation above has passed, so a
    ;; rejected constructor leaves no projection unit behind.
    (session-projection-registry-register projections ctx
                                           +turn-boundary-projection-definition+)
    (session-projection-registry-register projections ctx +inbox-projection-definition+)
    ;; Registered before the ownership effect, so the reverse unwind tears the
    ;; agents down first and only then joins the workers their tools ran on.
    (cordis:context-effect ctx
                           (lambda ()
                             (lambda () (dispatch-pool-dispose (%dispatch-pool service))))
                           "agentLoop.dispatchPool()")
    (cordis:context-effect ctx
                           (lambda () (lambda () (factory-ownership-dispose (%ownership service))))
                           "agentLoop.transactions()")
    (cordis:context-effect ctx
                           (lambda () (agent-registry-set-factory agents ctx service))
                           "agentLoop.setFactory()")
    (system-prompt-variable prompt ctx "provider"
                            (lambda (context) (%agent-option context #'agent-options-provider)))
    (system-prompt-variable prompt ctx "model"
                            (lambda (context) (%agent-option context #'agent-options-model)))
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
  "Start, or defer the resume of, every agent the configuration names.

A row with no resume identity is started now, with `sessionPersistence' deciding
between restore-or-create and a plain create.  A row naming a stored session
registers an injection effect instead, so the resume happens the moment a
persistence backend is mounted — or not at all, when none ever is."
  (let ((ctx (%runtime-ctx service)))
    (loop for entry across (getf (%resolved-config service) :agents)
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
                                          (%optional-service
                                           ctx +session-persistence-service-name+))))
                   (handler-case
                       (if (null persistence)
                           (agent-loop-create service configured-id options meta)
                           (%restore-or-create-configured service ctx persistence
                                                          configured-id options meta))
                     (error (condition)
                       (%report-configured-startup-failure service id "restore"
                                                           configured-id condition))))
                 (cordis:context-effect
                  ctx
                  (lambda ()
                    ;; The injection lives until the effect is disposed and
                    ;; answers its own teardown as that disposer: the resume waits
                    ;; for the session persistence service and runs when it
                    ;; appears, rather than being torn down on registration.
                    (let ((fiber
                            (cordis:context-inject
                             ctx (list +session-persistence-service-name+)
                             (lambda (child-ctx child-config)
                               (declare (ignore child-config))
                               (handler-case
                                   (%resume-with service ctx
                                                 (cordis:context-get
                                                  child-ctx +session-persistence-service-name+)
                                                 (list :resume-session-id resume-session-id
                                                       :agent-options options))
                                 (error (condition)
                                   (%report-configured-startup-failure
                                    service id "resume" resume-session-id condition)))))))
                      (lambda () (cordis:fiber-dispose fiber))))
                  (format nil "agentLoop.resume(~a)" id))))
    (values)))

(defun %report-configured-startup-failure (service config-id action session-id error)
  "Report a contained declarative-start failure to identity-bound consumers.

A factory that is already unloading suppresses the report: the failure belongs to
a startup the teardown itself cancelled.  Every listener runs, and a throwing one
is logged rather than allowed to replace the failure being reported."
  (when (factory-ownership-active-p (%ownership service))
    (let ((ctx (%runtime-ctx service))
          (payload (list :session-id session-id :error error)))
      (cordis:logger-warn
       (cordis:context-logger ctx) "~a"
       (format nil "agent ~s: config-driven ~a of ~s failed: ~a"
               config-id action session-id (error-chain error)))
      (dolist (callback (cordis::events-dispatch (cordis:context-events ctx)
                                                 :emit 'agent-loop/config-start-failed
                                                 (list payload) ctx))
        (handler-case (funcall callback payload)
          (error (condition)
            (cordis:logger-warn
             (cordis:context-logger ctx) "~a"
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
  publish
  dispose)

(defun %prepare (service owner-ctx id options session
                 &optional caller-signal handle parent-agent)
  "Construct the driver, scope, and one memoized teardown for a new agent.

The teardown is registered with the factory and the owner fiber BEFORE
publication, so a mid-setup unload rolls everything back; the signal fuses caller
cancellation with lifecycle teardown for the work in between."
  (%assert-agent-options options)
  (cordis:fiber-assert-active (cordis:context-fiber owner-ctx))
  (unless (factory-ownership-active-p (%ownership service))
    (error 'inactive-agent-loop-error))
  (when (and caller-signal (abort-signal-aborted-p caller-signal))
    (error (%creation-abort-reason caller-signal id)))
  (let* ((loop-ctx (%runtime-ctx service))
         (ownership (%ownership service))
         (agents (cordis:context-get loop-ctx +agents-service-name+))
         ;; Deactivation fuses three owners, each with its own reason: the
         ;; caller's cancellation signal, the owner fiber's unload, and factory
         ;; teardown.  It is registered BEFORE any resource exists, over mutable
         ;; slots, so an unload arriving while the scope is still minting finds a
         ;; working disposer instead of a leak.
         (abort (make-abort-signal))
         (machine nil)
         (detach-session nil)
         (detach-agent nil)
         (disposing nil)
         (untrack nil)
         (unfollow-owner nil)
         (publishing nil)
         (dispose-deferred nil)
         (unlisten-caller nil)
         (unlisten-factory nil))
    (labels ((on-caller-abort (reason)
               ;; The reason is the signal's own, which `%creation-abort-reason'
               ;; spells with this lifecycle's identity; the platform's abort
               ;; argument is likewise ignored.
               (declare (ignore reason))
               (abort-signal-abort abort (%creation-abort-reason caller-signal id)))
             (on-factory-teardown (reason)
               (declare (ignore reason))
               (abort-signal-abort abort
                                   (abort-signal-reason (factory-ownership-signal ownership))))
             (assert-live ()
               (when (abort-signal-aborted-p abort)
                 (error (%creation-abort-reason abort id))))
             (dispose (&optional owner-triggered)
               "Reverse teardown: stop the machine, close the handle, unwind."
               (cond
                 (disposing nil)
                 ;; Creation listeners retain the session and scope through their
                 ;; awaits, so a disposal they trigger runs when their dispatch
                 ;; unwinds — the port's reading of `await publication.promise'.
                 (publishing (setf dispose-deferred t) nil)
                 (t
                  (setf disposing t)
                  (abort-signal-abort abort
                                      (make-condition 'simple-error
                                                      :format-control
                                                      "agent ~s lifecycle disposed"
                                                      :format-arguments (list id)))
                  (when unlisten-caller (funcall unlisten-caller))
                  (when unlisten-factory (funcall unlisten-factory))
                  ;; Teardown failures are collected, never swallowed: registry,
                  ;; scope, and ownership cleanup always run to quiescence, then
                  ;; the memoized disposal signals what failed.
                  (let ((failures '()))
                    (handler-case
                        ;; Disposal IS a disposed-cause cancel.  New work sent
                        ;; after this point is the sender's bug — the registries
                        ;; are about to drop the agent, so nothing should still
                        ;; hold it.
                        (when machine
                          (agent-cancel machine (list :kind :disposed))
                          (scope-dispose (%agent-scope machine)))
                      (error (condition) (push condition failures)))
                    ;; The cancel above committed its closing events
                    ;; synchronously; the handle close drains them durably before
                    ;; releasing the write path.  That drain can be the first
                    ;; operation that surfaces a durability failure, so its error
                    ;; is retained rather than logged away.
                    (when handle
                      (handler-case (session-handle-close handle)
                        (error (condition) (push condition failures))))
                    (unwind-protect
                         (progn
                           (when detach-agent (funcall detach-agent))
                           (when detach-session (funcall detach-session)))
                      (when untrack (funcall untrack))
                      (when (and unfollow-owner (not owner-triggered))
                        (funcall unfollow-owner)))
                    (cond ((null failures) nil)
                          ((null (cdr failures)) (error (car failures)))
                          (t (error 'cordis:aggregate-error
                                    :errors (nreverse failures)))))))))
      (setf unlisten-caller (and caller-signal
                                 (abort-signal-listen caller-signal #'on-caller-abort))
            unlisten-factory
            (abort-signal-listen (factory-ownership-signal ownership) #'on-factory-teardown))
      (let ((prepared (%make-prepared-agent :id id :signal abort :dispose #'dispose)))
        (setf untrack (factory-ownership-track ownership #'dispose)
              unfollow-owner
              (cordis:context-effect
               owner-ctx
               (lambda ()
                 (setf machine (make-react-loop-agent loop-ctx id options session
                                                      :pool (%dispatch-pool service)))
                 (list
                  (lambda ()
                    ;; The original yields this after the owner-disposal arm below,
                    ;; and a generator effect runs its disposers newest first.  That
                    ;; arm suspends on the publication promise, so this one runs only
                    ;; once the disposal that arm began has finished — and by then
                    ;; `dispose' has already disposed the scope.  A synchronous port
                    ;; cannot suspend, so the same ordering is stated here: an
                    ;; in-flight or already-deferred disposal owns the scope and
                    ;; this position is spent.
                    (unless (or disposing dispose-deferred)
                      (scope-raw-dispose (%agent-scope machine))))
                  (lambda ()
                    ;; Owner disposal owns the same quiescence boundary.  Its
                    ;; teardown skips unregistering this already-running owner
                    ;; effect from inside itself.
                    (unless disposing
                      (abort-signal-abort
                       abort
                       (make-condition 'simple-error
                                       :format-control
                                       "agent ~s setup aborted: owner disposed during setup"
                                       :format-arguments (list id)))
                      (funcall #'dispose t)))))
               (format nil "agentLoop.lifecycle(~a)" id)))
        (handler-case
            (progn
              (unless machine
                (error 'missing-agent-driver-error :id id))
              (assert-live)
              (setf (prepared-agent-agent prepared) machine
                    (prepared-agent-publish prepared)
                    (lambda (source)
                      (setf publishing t)
                      (unwind-protect
                           (progn
                             (assert-live)
                             (setf detach-session
                                   (session-store-enter
                                    (cordis:context-get (agent-ctx machine)
                                                        +sessions-service-name+)
                                    (agent-ctx machine) session))
                             ;; The mounted backend routes announced live events
                             ;; into the active write handle by session id; the
                             ;; loop only owns the handle itself.
                             (setf detach-agent (agent-registry-enter agents machine parent-agent))
                             (session-store-announce
                              (cordis:context-get (agent-ctx machine) +sessions-service-name+)
                              session)
                             (assert-live)
                             (agent-registry-announce agents machine source
                                                      (prepared-agent-signal prepared))
                             (assert-live)
                             (list :agent machine :dispose #'dispose))
                        (setf publishing nil)
                        (when dispose-deferred
                          (setf dispose-deferred nil)
                          (funcall #'dispose)))))
              prepared)
          (error (condition)
            ;; Rollback swallows a disposal failure: the setup failure is primary.
            (handler-case (funcall #'dispose)
              (error () nil))
            (error condition)))))))

;;; ---------------------------------------------------------------------------
;;; Creating and publishing
;;; ---------------------------------------------------------------------------

(defun %create-stored-session (service session)
  "Take SESSION's write ownership when a persistence backend is mounted.

Nothing is appended here: the constructor seed never re-emits through
`session/event', so it is stored at the publication commit point instead.  A
failed or cancelled validation then closes an unmaterialized handle and leaves no
stored residue, so the same id can be created again."
  (let ((persistence (%optional-service (%runtime-ctx service)
                                       +session-persistence-service-name+)))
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
           (suffix (session-events session cursor)))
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
  (let* ((sessions (cordis:context-get (%runtime-ctx service) +sessions-service-name+))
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
                      (when setup
                        (funcall setup (prepared-agent-agent prepared)))
                      (%append-unstored-suffix stored session)
                      (funcall (prepared-agent-publish prepared) :startup)))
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
         ;; The commit is the publication boundary: mutable provisioning gets one
         ;; synchronous chance to re-validate before either registry is entered.
         (let ((commit (and setup
                            (funcall setup (agent-ctx (prepared-agent-agent prepared))
                                     (prepared-agent-agent prepared)))))
           (when commit (funcall commit)))
         (%append-unstored-suffix stored session)
         (funcall (prepared-agent-publish prepared) source))))))

(defmethod agent-factory-create-agent ((service agent-loop-service) owner-ctx options)
  "Create an owned agent on the caller-supplied session id in OPTIONS.

The caller's context structurally owns the lifecycle, so a preparation the caller
never reaches is released and a setup that fails rolls the transaction back."
  (let* ((ctx (%runtime-ctx service))
         (id (getf options :session-id))
         (preparation
           (make-session-preparation
            (session-store-prepare
             (cordis:context-get ctx +sessions-service-name+)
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
  (let ((persistence (%optional-service (%runtime-ctx service)
                                       +session-persistence-service-name+)))
    (unless persistence
      (error 'unconfigured-persistence-error))
    (%resume-with service owner-ctx persistence options)))

(defun %resume-with (service owner-ctx persistence options)
  "Resume through an explicit PERSISTENCE handle, as the deferred config path does.

Write ownership is taken FIRST, which excludes a concurrent resume of the same id:
in this process a live agent's handle holds the claim."
  (let* ((id (getf options :resume-session-id))
         (ctx (%runtime-ctx service))
         (owner-abort (make-abort-signal))
         (unfollow-owner
           (cordis:context-effect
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
                      (session-handle-append handle closers))
                    (setf preparation
                          (make-session-preparation
                           (session-store-prepare
                            (cordis:context-get ctx +sessions-service-name+)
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
           (cordis:fiber-assert-active (cordis:context-fiber owner-ctx))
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