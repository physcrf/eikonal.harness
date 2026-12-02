;;;; index.lisp --- shared service mounting and the production loop harness
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop-testkit (src/index.ts).
;;;;
;;;; Mounts the standard prerequisite spine for an AgentLoop test, and mounts the
;;;; production AgentLoop and exposes its narrow test-driver operations.  A caller
;;;; keeps ownership of its contexts, adapters, optional plugins, agents, and
;;;; teardown; the context owns every mounted service and remains responsible for
;;;; its disposal.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Promises are direct answers
;;;;     `mountAgentLoopTestDependencies' and `mountAgentLoopTestHarness' are
;;;;     `async' and every `await ctx.plugin(…)' is a suspension.  There is no
;;;;     event loop here: a plugin load is synchronous, so both functions answer
;;;;     their value directly and the harness's `create' answers the Agent rather
;;;;     than a Promise of one.
;;;;
;;;;   A failed load is re-signalled with FIBER-AWAIT
;;;;     Cordis records a startup failure on the fiber instead of signalling out
;;;;     of `ctx.plugin', so each mount awaits its fiber and rethrows.  That is
;;;;     what the original's rejected promise does: services activated earlier
;;;;     stay context-owned and unwind with the context, and the caller sees the
;;;;     failure at the mount that produced it.
;;;;
;;;;   The plugin names are symbols and the configuration keys are keywords
;;;;     `ctx.plugin(LlmRuntime)' is `(CONTEXT-PLUGIN ctx 'llm-runtime)' — a
;;;;     plugin is matched by name identity — and `{ agents: [] }' is
;;;;     `(:agents #())', because a configuration is a plist here and an array is
;;;;     a general vector.
;;;;
;;;;   The harness is a struct with operation functions
;;;;     The original answers an object literal whose two methods are `create' and
;;;;     `claim'.  A Common Lisp struct cannot carry methods, so the value is an
;;;;     AGENT-LOOP-TEST-HARNESS holding the loop service, and its two operations
;;;;     are HARNESS.CREATE and HARNESS.CLAIM.
;;;;
;;;;   `ctx.agentLoop.create' is AGENT-LOOP-CREATE on the loop service
;;;;     The service is read from the context by the name it registered under and
;;;;     asked to create; the caller-supplied identity, options, and metadata are
;;;;     forwarded unchanged.
;;;;
;;;;   The `DriverInbox' cast is the loop's own claim operation
;;;;     `(agent.inbox as DriverInbox).claim(target, turn)' has no interface cast
;;;;     here: the claim operation is the loop package's INBOX-CLAIM on the
;;;;     agent's Inbox, and the driver face is therefore not a second interface
;;;;     this module has to declare.

(in-package #:eikonal.harness.test-support.agent-loop-testkit)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun %mount (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering its fiber.

The awaited load is what the original's `await ctx.plugin(…)' amounts to; a mount
that is still pending when its fiber is asked to settle is driven to a stable
state first."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun mount-native-executor (ctx)
  "Select native execution through the native service.

CTX must already provide the tool registry; the service is mounted through the
adapter exactly as a composition row mounts it."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.tool-executor:make-native-executor
                :registry (cordis:context-get
                           ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))
         :provide nil)))

(defun mount-agent-loop-test-dependencies (ctx &optional options)
  "Mount the standard prerequisite services for an AgentLoop test on CTX.

The function deliberately does not mount AgentLoop or register an adapter, so a
test keeps control of load order and the topology under test.  OPTIONS may state
`:SYSTEM-PROMPT' (forwarded to the prompt registry) and `:TOOLS' (forwarded to the
tool registry); each defaults to that service's own empty configuration.

CTX owns every mounted service and is responsible for its disposal.  A plugin-load
failure is signalled out of the mount that produced it; services activated earlier
remain context-owned and unwind with CTX."
  (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
  (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
  ;; An absent option is a stated empty configuration: `%MOUNT' resolves a
  ;; NIL config through the plugin's own schema defaults, which is the original's
  ;; `options.systemPrompt ?? {}' and `options.tools ?? {}' exactly.
  (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration (getf options :system-prompt))
  (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime
   ctx :configuration (getf options :tools))
  ;; The execution form is a composition decision; the kit supplies the native
  ;; executor a shipped composition loads, through the native service the trees
  ;; now mount.
  (mount-native-executor ctx)
  (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
  (values))

;;; ---------------------------------------------------------------------------
;;; The harness
;;; ---------------------------------------------------------------------------

(defstruct (agent-loop-test-harness
            (:constructor %make-agent-loop-test-harness (service)))
  "The production AgentLoop's narrow test-driver face.

SERVICE is the loop service the harness mounted; it is what HARNESS.CREATE asks
for an Agent, and it keeps the loop the context owns reachable for as long as the
harness is held.  The original answers a `{ create, claim }' object literal; a
Common Lisp struct cannot carry methods, so the two operations are functions
below."
  (service nil))

(defun optional-host-service (ctx name)
  "CTX's service NAME, or NIL when the tree provides none."
  (handler-case (eikonal.harness.native.compat:host-service ctx name)
    (error () nil)))

(defun make-native-agent-loop (ctx &key configuration)
  "Construct the native loop over CTX's deployments, without mounting it.

The loop is a plain native service: every deployment it needs arrives here as a
constructor argument, exactly as the composition row builds it.  CTX is the
loop's own inject-carrying context (see MOUNT-AGENT-LOOP-TEST-HARNESS)."
  (make-agent-loop-service
   :context ctx
   :configuration configuration
   :agents (eikonal.harness.native.compat:host-service ctx +agents-service-name+)
   :sessions (eikonal.harness.native.compat:host-service ctx +sessions-service-name+)
   :tool-runtime (eikonal.harness.native.compat:host-service ctx +tool-runtime-service-name+)
   :system-prompt (eikonal.harness.native.compat:host-service
                   ctx +system-prompt-service-name+)
   :projections (eikonal.harness.native.compat:host-service
                 ctx +session-projections-service-name+)
   :settings (optional-host-service ctx 'eikonal.harness.native.settings:settings)
   :persistence (optional-host-service ctx +session-persistence-service-name+)))

(defun %mount-native-loop (loop-ctx)
  "Mount the loop built over LOOP-CTX, providing it on LOOP-CTX's root."
  (let ((service (make-native-agent-loop loop-ctx :configuration (list :agents #()))))
    (%mount (cordis:context-root loop-ctx)
            'eikonal.harness.native.compat:native-context-plugin
            (list :services (list service)
                  :provide (list (cons (eikonal.harness.native.service:service-name service)
                                       +agent-loop-service-name+)))))
  (%make-agent-loop-test-harness
   (context-get (cordis:context-root loop-ctx) +agent-loop-service-name+)))

(defun mount-agent-loop-test-harness (ctx)
  "Mount the production AgentLoop on CTX and answer its test-driver face.

The native service's own name (`:AGENT-LOOP-SERVICE') is mapped onto
+AGENT-LOOP-SERVICE-NAME+, the key a consumer resolves.

The loop is built over an inject-carrying child context rather than CTX itself:
an Agent's scope is a child of the loop's context, and `start-in-process-run'
resolves `agents' from that scope the way a composition row's `:inject'
declaration lets it.  Mount MOUNT-AGENT-LOOP-TEST-DEPENDENCIES, and any
load-order-sensitive consumers, before calling this.  CTX owns the loop and every
Agent the harness creates."
  (let ((harness nil))
    (context-inject
     ctx
     (list +agents-service-name+
           +sessions-service-name+
           'eikonal.harness.native.llm:llm
           +tool-runtime-service-name+
           +system-prompt-service-name+
           +session-projections-service-name+)
     (lambda (loop-ctx config)
       (declare (ignore config))
       (setf harness (%mount-native-loop loop-ctx))))
    (or harness
        (error "the agent loop's deployments are not mounted on this context"))))

(defun harness.create (harness id &optional options meta)
  "Create a production Agent and fresh Session under the shared ID.

OPTIONS is the concrete loop options (a plist) and META the optional fresh-session
workspace metadata.  Answers the published production Agent after creation
completes; the harness's context owns it."
  (agent-loop-create (agent-loop-test-harness-service harness) id options meta))

(defun harness.claim (harness agent target turn)
  "Admit pending messages through the production loop driver's claim operation.

AGENT is an Agent returned by HARNESS.CREATE, TARGET the boundary whose pending
input is admitted, and TURN the turn that owns the admitted messages.  Answers the
next-step messages followed by one next-turn message when TARGET requests it.

HARNESS is accepted to mirror the original's `harness.claim(…)' face, but the
claim reaches the live Agent's own Inbox and reads nothing from the harness."
  (declare (ignore harness))
  (inbox-claim (agent-inbox agent) target turn))
