;;;; tree.lisp --- the minimal plugin tree as data, and the file it is written to
;;;;
;;;; Port of the portable subset of
;;;; `packages/bundle/sdk-minimal/cordis.patch.yml'.  Upstream's bundle is a
;;;; YAML overlay whose rows name npm packages and whose `disabled' members are
;;;; JavaScript expressions; a host here mounts a configuration that is Lisp data
;;;; and is read, never loaded, so the rows are built in code and written to a
;;;; file that BOOT-TREE reads and mounts through EIKONAL.HARNESS.NATIVE.HOST.
;;;;
;;;; `llm-retry' is carried.  The port of @deepseek-ai/dsh-llm-retry now includes
;;;; the service that injects `agents' and `sessionProjections' and listens on
;;;; `agent/request-error', which is what the row names; an earlier reading of
;;;; this file left the row out because only the retry decision core was ported.
;;;; It sits after `session-projection' rather than at upstream's own position —
;;;; after `agent' and before a `jobs-local' row this tree does not carry —
;;;; because this tree states its rows in dependency order and the projection
;;;; registry is what the plugin injects.  Every service the tree does mount
;;;; resolves, and the audit sees no inactive entry.
;;;;
;;;; Differently from the original:
;;;;
;;;;   Rows name this port's plugins, not npm packages
;;;;     `@deepseek-ai/dsh-subprocess-local' is the plugin `local-subprocess-runtime'
;;;;     here, `@deepseek-ai/dsh-terminal' is `terminal-session-service', and
;;;;     `@deepseek-ai/dsh-tools' is `tool-runtime'.  The ids are upstream's, or
;;;;     the nearest name for a row upstream folds into `sdk-app-startup'.  The
;;;;     `timer' row and the `deepseek-llm-api-extensions' row keep upstream's
;;;;     names, because this port's plugins carry the same ones.
;;;;   The workspace root and the endpoint are data, not expressions
;;;;     Upstream computes them with `!!js process.cwd()' and an environment read
;;;;     in the loader's expression scope.  This port reads them in the driver
;;;;     configuration, which is where a host states its own values, and writes
;;;;     the resolved strings into the file.
;;;;   `sandbox' is not mounted
;;;;     Nothing in this tree injects the `sandbox' service, and the only reader —
;;;;     terminal-bash's `spawnArgv' under a mode other than danger-full-access —
;;;;     fails closed when it is absent.  Under `:danger-full-access' no provider
;;;;     is consulted, so the row is unnecessary; the reasoning is recorded in
;;;;     log.md.
;;;;   Omitted upstream rows
;;;;     `session-log-deepseek', `plugin-package-inventory-deepseek',
;;;;     `session-title', `mcp-resources', `jobs-local', the four `invariants'
;;;;     rows, `terminal-pwsh' and `persistent-pwsh' (Windows-only, and the pwsh
;;;;     dialect is not ported), `session-persistence-jsonl', and `sandbox'.
;;;;     Each is an optional producer or a persistence backend a one-turn driver
;;;;     does not use.

(in-package #:eikonal.harness.boot.minimal)

;; The store takes no host service — the context that owns a session arrives as
;; an explicit argument to every entry point — so the rule names the class alone.
(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent:agent-registry (host config)
  :context host
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.timer:timer-service (host config)
  :context host)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions-service
    (host config)
  :context host)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-projection:session-projection-registry (host config)
  :on (eikonal.harness.native.host:listener-capability host))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :system-prompt)) host config)
  (eikonal.harness.native.system-prompt:make-system-prompt
   :context host
   :configuration config
   :emit (eikonal.harness.native.host:emitter-capability host)))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.sandbox-policy:sandbox-policy (host config)
  :context host
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :system-prompt (handler-case
                     (eikonal.harness.native.host:host-service
                      host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                   (error () nil))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-loop:agent-loop-service (host config)
  :context host
  :configuration config
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :tool-runtime (eikonal.harness.native.host:host-service
                 host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :system-prompt (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session:session-store (host config))

;; The `tools' row's native service.  The prompt registry is required; the four
;; capability seams are optional, and this profile mounts only the sandbox-policy
;; one, so the rule degrades the rest to NIL.  The rule lives beside the
;; composition because the driver knows which rows provide the seams.
(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tools:tool-runtime-service (host config)
  :context host
  :system-prompt (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :configuration config
  :ptc-runtime (handler-case
                   (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.ptc-runtime:+ptc-runtime-service-name+)
                 (error () nil))
  :approval (handler-case
                (eikonal.harness.native.host:host-service
                 host eikonal.harness.native.user-approval:+approval-service-name+)
              (error () nil))
  :sandbox-policy (handler-case
                      (eikonal.harness.native.host:host-service
                       host eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                    (error () nil))
  :working-directory (handler-case
                         (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.working-directory:+working-directory-service-name+)
                       (error () nil))
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-executor:native-executor (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.llm:llm-runtime (host config)
  :context host)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.llm-deepseek:llm-deepseek-service (host config)
  :context host
  :configuration config
  :fetch (getf config :fetch)
  :extensions (handler-case
                  (eikonal.harness.native.host:host-service
                   host 'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions)
                (error () nil)))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :local-subprocess-runtime)) host config)
  "The local subprocess backend has no configuration."
  (declare (ignore name host config))
  (eikonal.harness.native.subprocess-local:make-local-subprocess-runtime))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.terminal:terminal-session-service (host config)
  ;; The source registry read `ctx.agents' from the root; the native service takes
  ;; it as a constructor argument.  The agent row precedes this one, so the lookup
  ;; resolves.
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+))

;; The shell provider's dependencies are all constructor arguments now, and this
;; profile mounts no `sandbox' row: under `danger-full-access' no spawn consults
;; it, so the rule degrades that argument to NIL exactly as the backend's
;; `spawn-argv' expects.
(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.terminal-bash:terminal-bash-service (host config)
  :terminals (eikonal.harness.native.host:host-service
              host eikonal.harness.native.terminal:+terminals-service-name+)
  :sandbox-policy (eikonal.harness.native.host:host-service
                   host eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
  :sandbox (handler-case
               (eikonal.harness.native.host:host-service
                host eikonal.harness.native.sandbox:+sandbox-service-name+)
             (error () nil))
  :subprocess (eikonal.harness.native.host:host-service
               host eikonal.harness.native.subprocess:+subprocess-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-bash-persistent:tool-bash-persistent-service (host config)
  :context host
  :services
  (list :tools (eikonal.harness.native.host:host-service
                host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :terminals (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.terminal:+terminals-service-name+))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.llm-retry:llm-retry-service (host config)
  :context host
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :logger (eikonal.harness.native.host:context-logger host)
  :configuration config)

(alexandria:define-constant +default-provider+ "deepseek-official"
  :test #'equalp
  :documentation "The provider route a deployment's agent uses when the driver config names none.

It is the route llm-deepseek registers; that package keeps the name in an
unexported constant, so the string is stated here rather than imported.")

(alexandria:define-constant +default-model+ "deepseek-flash"
  :test #'equalp
  :documentation "The model a deployment's agent uses when the driver config names none.")

(alexandria:define-constant +default-api-key-env+ "DEEPSEEK_API_KEY"
  :test #'equalp
  :documentation "The credential reference llm-deepseek resolves when the driver config names none.")

(alexandria:define-constant +base-url-env+ "DEEPSEEK_BASE_URL"
  :test #'equalp
  :documentation "The environment variable naming the endpoint when the driver config names none.")

(alexandria:define-constant +system-prompt-env+ "DSH_SYSTEM_PROMPT"
  :test #'equalp
  :documentation "The environment variable naming the deployment persona the upstream row states.")

(alexandria:define-constant +context-window-env+ "DSH_CONTEXT_WINDOW"
  :test #'equalp
  :documentation "The environment variable overriding the model's context capacity.")

(alexandria:define-constant +default-context-window+ 1000000
  :test #'equalp
  :documentation "The context capacity `sdk-minimal' gives the model when the environment states none.")

(alexandria:define-constant +default-persona-prefix+ "You are a helpful software engineer assistant."
  :test #'equalp
  :documentation "The persona `sdk-minimal' gives the model when the environment states none.")

(alexandria:define-constant +omitted-upstream-rows+ '("session-log-deepseek" "plugin-package-inventory-deepseek" "session-title"
    "mcp-resources" "jobs-local" "invariants" "session-invariant"
    "agent-invariant" "scope-invariant" "agent-loop-invariant" "terminal-pwsh"
    "persistent-pwsh" "sessions" "sandbox")
  :test #'equalp
  :documentation "Upstream bundle rows this tree does not mount, and why.

The first thirteen are optional producers, Windows-only variants, or persistence
backends a one-turn driver does not use.  `sandbox' is unnecessary under
danger-full-access.")

;;; ---------------------------------------------------------------------------
;;; The rows
;;; ---------------------------------------------------------------------------

(defun %tree-rows (config)
  "The minimal tree's rows, in mount order, for CONFIG.

CONFIG is a driver configuration plist carrying at least :WORKSPACE, and may
carry :BASE-URL, :API-KEY-ENV, and :PROTOCOL.  Each row is a loader entry option
plist the same shape a configuration file holds.

The order is the dependency order: every service a plugin injects is mounted
before it.  session-projection precedes sandbox-policy, which injects it;
system-prompt precedes tool-runtime, which injects it; and the six deployments
agent-loop injects all precede it."
  (let* ((view (ensure-minimal-config config))
         (workspace (minimal-config-workspace view))
         (base-url (minimal-config-base-url view))
         (api-key-env (minimal-config-api-key-env view))
         (protocol (minimal-config-protocol view)))
    (list
     ;; The registry is a native service now, and the row states it the way every
     ;; other native row does: the bundle names the keyword its hosted rule
     ;; constructs and maps the service's own name onto the key consumers read.
     (list :id "agent-registry" :name "native-context-plugin"
           :inject (list eikonal.harness.native.session-projection:+session-projections-service-name+)
           :config (list :services (vector :agent-registry)
                         :provide (list (cons :agent-registry
                                              eikonal.harness.native.agent:+agents-service-name+))))
     ;; The native session store through the service-bundle row.  The row states
     ;; the native keyword the hosted rule above constructs and maps it to the
     ;; key consumers resolve, +SESSIONS-SERVICE-NAME+.
     (list :id "session-store" :name "native-context-plugin"
           :config (list :services (vector :session-store)
                         :provide (list (cons :session-store
                                              eikonal.harness.native.session:+sessions-service-name+))))
     (list :id "session-projection" :name "native-context-plugin"
           :config (list :services (vector :session-projection-registry)
                         :provide (list (cons :session-projection-registry
                                              eikonal.harness.native.session-projection:+session-projections-service-name+))))
     ;; Upstream's `sdk-minimal' row for @deepseek-ai/dsh-llm-retry.  It is placed
     ;; after the projection registry it injects rather than at upstream's own
     ;; position, which is after `agent' and before a `jobs-local' row this tree
     ;; does not carry; see the file header.
     (list :id "llm-retry" :name "native-context-plugin"
           :config (list :services (vector :llm-retry-service) :provide nil)
           :inject (list eikonal.harness.native.agent:+agents-service-name+
                         eikonal.harness.native.session-projection:+session-projections-service-name+))
     (list :id "sandbox-policy" :name "native-context-plugin"
           :inject (list eikonal.harness.native.session-projection:+session-projections-service-name+)
           :config (list :services (vector :sandbox-policy)
                         :provide (list (cons :sandbox-policy
                                              eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+))
                         :config (list :mode :danger-full-access :workspace-root workspace)))
     (list :id "subprocess-local" :name "native-context-plugin"
           :config (list :services (vector :local-subprocess-runtime)
                         :provide (list (cons :local-subprocess-runtime
                                              eikonal.harness.native.subprocess:+subprocess-service-name+))))
     (list :id "terminal" :name "native-context-plugin"
           :inject (list eikonal.harness.native.agent:+agents-service-name+)
           :config (list :services (vector :terminal-session-service)
                         :provide (list (cons :terminal-session-service
                                              eikonal.harness.native.terminal:+terminals-service-name+))))
     ;; Upstream's `sdk-minimal' row states `timeoutMs: 300000' (ten times this
     ;; provider's own 30000 default); the backend type is also left at its default
     ;; spelling here because the port states it explicitly.  The row provides no
     ;; key of its own: the backend registers in the `terminals' service the row
     ;; above mounts, and the injection list is the services the hosted rule reads.
     (list :id "terminal-bash" :name "native-context-plugin"
           :config (list :services (vector :terminal-bash-service)
                         :provide nil
                         :config (list :backend-type "shell" :timeout-ms 300000))
           :inject eikonal.harness.native.terminal-bash:+terminal-bash-inject+)
     ;; Upstream's `timer' row (`@deepseek-ai/cordis-plugin-timer').  Part of the
     ;; minimal bundle and this port has the plugin, so it is carried; nothing in
     ;; this tree injects the service, so the row adds a provider no other row
     ;; reads rather than a dependency.
     (list :id "timer" :name "native-context-plugin"
           :config (list :services (vector :timer-service)
                         :provide (list (cons :timer-service
                                              eikonal.harness.native.timer:+timer-service-name+))))
     ;; Upstream's `sdk-minimal' row states all three: no harness identity, no
     ;; runtime context, and the deployment persona from `DSH_SYSTEM_PROMPT' or its
     ;; own sentence.  Without the config the row activated with every one of them
     ;; reversed — the minimal profile handed the model the standard identity and
     ;; the runtime block and no persona at all.
     (list :id "system-prompt" :name "native-context-plugin"
           :config (list :services (vector :system-prompt)
                         :provide (list (cons :system-prompt
                                              eikonal.harness.native.system-prompt:+system-prompt-service-name+))
                         :config (list :include-harness-identity nil
                                       :include-runtime-context nil
                                       :persona-prefix (or (minimal-config-system-prompt view)
                                                           +default-persona-prefix+))))
     ;; The tool registry is the native service now.  Its prompt registry and its
     ;; optional capability seams are constructor arguments the hosted rule
     ;; resolves; this profile mounts the prompt and sandbox-policy rows only, so
     ;; the row injects those two and the rule degrades the rest to NIL.  The
     ;; row's `:provide' entry maps the service's own name
     ;; (`:TOOL-RUNTIME-SERVICE') onto +TOOL-RUNTIME-SERVICE-NAME+.
     (list :id "tool-runtime" :name "native-context-plugin"
           :config (list :services (vector :tool-runtime-service)
                         :provide (list (cons :tool-runtime-service
                                              eikonal.harness.native.tools:+tool-runtime-service-name+)))
           :inject (list eikonal.harness.native.system-prompt:+system-prompt-service-name+
                         eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+))
     (list :id "tool-executor-native" :name "native-context-plugin"
           :config (list :services (vector :native-executor) :provide nil)
           :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+))
     ;; Upstream's `persistent-bash' row (`@deepseek-ai/dsh-tool-bash-persistent'),
     ;; carried here because the one turn a driver runs reaches the shell through
     ;; the `bash' tool; it is a consumer of the `tools' and `terminals' services
     ;; mounted above, so it comes after them.
     (list :id "persistent-bash" :name "native-context-plugin"
           :config (list :services (vector :tool-bash-persistent-service)
                         :provide nil)
           :inject eikonal.harness.native.tool-bash-persistent:+tool-bash-persistent-inject+)
     (list :id "llm-runtime" :name "native-context-plugin"
           :config (list :services (vector :llm-runtime)
                         :provide (list (cons :llm-runtime
                                              'eikonal.harness.native.llm:llm))))
     ;; Upstream's `deepseek-llm-api-extensions' row.  Carried because
     ;; llm-deepseek reads the registry when it is present, as upstream's adapter
     ;; does; with no provider registered it answers the same empty field set the
     ;; adapter falls back to when the service is absent.
     (list :id "deepseek-llm-api-extensions" :name "native-context-plugin"
           :config (list :services (vector :deepseek-llm-api-extensions-service)
                         :provide (list (cons :deepseek-llm-api-extensions-service
                                              'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions))))
     (list :id "llm-deepseek" :name "native-context-plugin"
           :inject (list 'eikonal.harness.native.llm:llm)
           :config (list :services (vector :llm-deepseek-service)
                         :provide nil
                         :config
                   (append (list :api-key-env api-key-env
                                 ;; The transport seam, carried as the symbol a
                                 ;; host's fetch has: the tree is read from a
                                 ;; data file, so a function cannot be printed,
                                 ;; while a package-qualified symbol can be read
                                 ;; back and is callable.
                                 :fetch 'eikonal.harness.util.http:http-request)
                           (when protocol (list :protocol protocol))
                           (when base-url (list :base-url base-url))
                           ;; Upstream's `defaultContextWindow: Number(env
                           ;; .DSH_CONTEXT_WINDOW ?? 1000000)'.
                           (list :default-context-window
                                 (or (minimal-config-context-window view)
                                     +default-context-window+)))))
     (list :id "agent-loop" :name "native-context-plugin"
           :inject (list eikonal.harness.native.agent:+agents-service-name+
                         eikonal.harness.native.session:+sessions-service-name+
                         eikonal.harness.native.tools:+tool-runtime-service-name+
                         eikonal.harness.native.system-prompt:+system-prompt-service-name+
                         eikonal.harness.native.session-projection:+session-projections-service-name+)
           :config (list :services (vector :agent-loop-service)
                         :provide (list (cons :agent-loop-service
                                              eikonal.harness.native.agent-loop:+agent-loop-service-name+))
                         :config (list :agents #()))))))

(defun tree-rows (config)
  "The minimal tree's rows; with :DISABLE-TOOLS, the tool rows are removed.

:DISABLE-TOOLS is the evaluation control arm: the model still runs, but it sees
no tool schemas at all, so a task that needs to read a file cannot be solved by
calling `bash'.  The rows are removed rather than denied so the agent's request
carries no tools field."
  (let* ((view (ensure-minimal-config config))
         (rows (%tree-rows config)))
    (if (minimal-config-disable-tools view)
        (remove-if (lambda (row)
                     (member (getf row :id)
                             '("persistent-bash")
                             :test #'string=))
                   rows)
        rows)))


(defun write-tree-file (config &key extra-rows)
  "Write tree-rows for CONFIG to a fresh file and answer its namestring.

EXTRA-ROWS is appended after the profile's own rows, in the order given.  It is
how a co-resident host adds one plugin (an editor's buffer tools, say) without
editing this file: the row is data, the profile is the default composition.

The file is written with `*print-readably*' bound, so a workspace path holding
reader syntax round-trips, and it is read back by READ-TREE-FILE with
`*read-eval*' off."
  (let ((path (merge-pathnames
               (format nil "dsh-minimal-driver-~a.lisp"
                       (eikonal.harness.util.crypto:random-uuid))
               (uiop:temporary-directory))))
    (with-open-file (out path :direction :output
                              :if-exists :supersede
                              :if-does-not-exist :create
                              :external-format :utf-8)
      (let ((*print-readably* t))
        (prin1 (append (tree-rows config) (copy-list extra-rows)) out)
        (terpri out)))
    (namestring path)))
