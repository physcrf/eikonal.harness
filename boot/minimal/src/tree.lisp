;;;; tree.lisp --- the minimal plugin tree as data, and its deployment manifest
;;;;
;;;; Port of the portable subset of
;;;; `packages/bundle/sdk-minimal/cordis.patch.yml'.  Upstream's bundle is a
;;;; YAML overlay whose rows name npm packages and whose `disabled' members are
;;;; JavaScript expressions; here the composition root constructs the service
;;;; objects itself (the %-functions below), and a row is the deployment
;;;; manifest: id, configuration, and the constructor to call.  A service's
;;;; dependencies travel on the instance's own metadata, so the
;;;; row states no injection list.
;;;; EIKONAL.HARNESS.NATIVE.HOST:MOUNT-TREE mounts those objects and owns their
;;;; lifecycle.  RH3.1 dropped the generated file and the keyword-rule /
;;;; `:provide' indirection on this profile; WRITE-TREE-FILE remains the manifest
;;;; for diff, preset swap, or debugging.
;;;;
;;;; `llm-retry' is carried.  The port of @deepseek-ai/dsh-llm-retry now includes
;;;; the service that injects `agents' and `sessionProjections' and listens on
;;;; `agent/request-error', which is what the row names; an earlier reading of
;;;; this file left the row out because only the retry decision core was ported.
;;;; It sits after `session-projection' rather than at upstream's own position —
;;;; after `agent' and before a `jobs-local' row this tree does not carry —
;;;; because the retry service's own dependencies name the projection registry.
;;;; Every service the tree does mount resolves, and the audit sees no inactive
;;;; entry.
;;;;
;;;; Divergences: docs/PORT-DIFF.md §1 boot.minimal (why, not how).

(in-package #:eikonal.harness.boot.minimal)

;;; ---------------------------------------------------------------------------
;;; The object graph (RH3.1)
;;; ---------------------------------------------------------------------------
;;;
;;; Each function below is one node of the minimal composition: it calls the
;;; service constructor with its dependencies already resolved as objects and
;;; passes the dependency names as the service's own metadata.  The row that
;;; names it is the deployment manifest -- id and configuration payload -- while
;;; the loader schedules on the service dependencies the node states; the loader
;;; does not need a keyword rule to build the node.
;;;
;;; A service consumers resolve is constructed under its public service name, so
;;; the default publish (the service's own name) is the key a consumer reads and
;;; the rows carry no `:provide' mapping.  A service that is not published keeps
;;; its class keyword and the row states `:provide nil'.

(defun %agent-registry (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.agent:agent-registry
                 :name eikonal.harness.native.agent:+agents-service-name+
                 :dependencies
                 (list eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :context host
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :on (eikonal.harness.native.host:listener-capability host)))

(defun %session-store (host config)
  (declare (ignore host config))
  (make-instance 'eikonal.harness.native.session:session-store
                 :name eikonal.harness.native.session:+sessions-service-name+))

(defun %session-projections (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.session-projection:session-projection-registry
                 :name
                 eikonal.harness.native.session-projection:+session-projections-service-name+
                 :on (eikonal.harness.native.host:listener-capability host)))

(defun %llm-retry (host config)
  (make-instance 'eikonal.harness.native.llm-retry:llm-retry-service
                 :context host
                 :dependencies
                 (list eikonal.harness.native.agent:+agents-service-name+
                       eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :registry
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :logger (eikonal.harness.native.host:context-logger host)
                 :configuration config))

(defun %sandbox-policy (host config)
  (make-instance 'eikonal.harness.native.sandbox-policy:sandbox-policy
                 :name
                 eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+
                 :dependencies
                 (list eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :context host
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :system-prompt
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :configuration
                 (eikonal.harness.native.sandbox-policy:make-sandbox-policy-config
                  config)))

(defun %local-subprocess-runtime (host config)
  (declare (ignore host config))
  (eikonal.harness.native.subprocess-local:make-local-subprocess-runtime
   :name eikonal.harness.native.subprocess:+subprocess-service-name+))

(defun %terminal-session-service (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.terminal:terminal-session-service
                 :name eikonal.harness.native.terminal:+terminals-service-name+
                 :dependencies
                 (list eikonal.harness.native.agent:+agents-service-name+)
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)))

(defun %terminal-bash-service (host config)
  (make-instance 'eikonal.harness.native.terminal-bash:terminal-bash-service
                 :dependencies eikonal.harness.native.terminal-bash:+terminal-bash-inject+
                 :terminals
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.terminal:+terminals-service-name+)
                 :sandbox-policy
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                 :sandbox (eikonal.harness.native.host:host-service
                           host eikonal.harness.native.sandbox:+sandbox-service-name+)
                 :subprocess
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.subprocess:+subprocess-service-name+)
                 :configuration
                 (eikonal.harness.native.terminal-bash:make-terminal-bash-config
                  config)))

(defun %timer-service (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.timer:timer-service
                 :name eikonal.harness.native.timer:+timer-service-name+
                 :context host))

(defun %system-prompt (host config)
  (eikonal.harness.native.system-prompt:make-system-prompt
   :name eikonal.harness.native.system-prompt:+system-prompt-service-name+
   :context host
   :configuration
   (eikonal.harness.native.system-prompt:make-system-prompt-config config)
   :emit (eikonal.harness.native.host:emitter-capability host)))

(defun %tool-runtime (host config)
  (make-instance 'eikonal.harness.native.tools:tool-runtime-service
                 :name eikonal.harness.native.tools:+tool-runtime-service-name+
                 :dependencies
                 (list eikonal.harness.native.system-prompt:+system-prompt-service-name+
                       eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                 :context host
                 :system-prompt
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :configuration
                 (eikonal.harness.native.tools:make-tool-runtime-config config)
                 :ptc-runtime
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.ptc-runtime:+ptc-runtime-service-name+)
                 :approval
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.user-approval:+approval-service-name+)
                 :sandbox-policy
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                 :working-directory
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.working-directory:+working-directory-service-name+)
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))))

(defun %native-executor (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.tool-executor:native-executor
                 :dependencies
                 (list eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :registry
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.tools:+tool-runtime-service-name+)))

(defun %tool-bash-persistent-service (host config)
  (make-instance 'eikonal.harness.native.tool-bash-persistent:tool-bash-persistent-service
                 :dependencies
                 eikonal.harness.native.tool-bash-persistent:+tool-bash-persistent-inject+
                 :context host
                 :services
                 (list :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+)
                       :terminals
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.terminal:+terminals-service-name+))
                 :configuration
                 (eikonal.harness.native.tool-bash-persistent:make-tool-bash-persistent-config
                  config)))

(defun %llm-runtime (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.llm:llm-runtime
                 :name 'eikonal.harness.native.llm:llm
                 :context host))

(defun %deepseek-llm-api-extensions (host config)
  (declare (ignore config))
  (make-instance
   'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions-service
   :name 'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions
   :context host))

(defun %llm-deepseek (host config)
  (make-instance 'eikonal.harness.native.llm-deepseek:llm-deepseek-service
                 :dependencies
                 (list 'eikonal.harness.native.llm:llm)
                 :context host
                 :configuration
                 (eikonal.harness.native.llm-deepseek:make-llm-deepseek-config config)
                 :fetch (getf config :fetch)
                 :extensions
                 (eikonal.harness.native.host:host-service
                  host
                  'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions)))

(defun %agent-loop-service (host config)
  (make-instance 'eikonal.harness.native.agent-loop:agent-loop-service
                 :name eikonal.harness.native.agent-loop:+agent-loop-service-name+
                 :dependencies
                 (list eikonal.harness.native.agent:+agents-service-name+
                       eikonal.harness.native.session:+sessions-service-name+
                       eikonal.harness.native.tools:+tool-runtime-service-name+
                       eikonal.harness.native.system-prompt:+system-prompt-service-name+
                       eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :context host
                 :configuration
                 (eikonal.harness.native.agent-loop:make-agent-loop-settings config)
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)
                 :sessions
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.session:+sessions-service-name+)
                 :tool-runtime
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :system-prompt
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)))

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

Each row is the deployment manifest of one node: the id a diagnostic names, the
configuration the constructor receives, and the constructor it names.  The
service instance carries its dependency names, so the loader schedules on that
metadata rather than a duplicated `:INJECT' list.  RH3.1: the loader mounts the
object the constructor answers; the row no longer names a keyword rule or maps
its service onto a consumer key, because %AGENT-REGISTRY and friends construct
under the public service name directly.

CONFIG is a driver configuration plist carrying at least :WORKSPACE, and may
carry :BASE-URL, :API-KEY-ENV, and :PROTOCOL.

The row order is only a stable presentation order: a row whose service names a
dependency that is not mounted yet goes pending and is retried after the
dependency appears."
  (let* ((view (ensure-minimal-config config))
         (workspace (minimal-config-workspace view))
         (base-url (minimal-config-base-url view))
         (api-key-env (minimal-config-api-key-env view))
         (protocol (minimal-config-protocol view)))
    (list
     (list :id "agent-registry" :name "native-context-plugin"
           :config (list :services (vector '%agent-registry)))
     (list :id "session-store" :name "native-context-plugin"
           :config (list :services (vector '%session-store)))
     (list :id "session-projection" :name "native-context-plugin"
           :config (list :services (vector '%session-projections)))
     ;; Upstream's `sdk-minimal' row for @deepseek-ai/dsh-llm-retry.  It is
     ;; placed after the projection registry it injects rather than at upstream's
     ;; own position, which is after `agent' and before a `jobs-local' row this
     ;; tree does not carry; see the file header.
     (list :id "llm-retry" :name "native-context-plugin"
           :config (list :services (vector '%llm-retry) :provide nil))
     (list :id "sandbox-policy" :name "native-context-plugin"
           :config (list :services (vector '%sandbox-policy)
                         :config (list :mode :danger-full-access
                                       :workspace-root workspace)))
     (list :id "subprocess-local" :name "native-context-plugin"
           :config (list :services (vector '%local-subprocess-runtime)))
     (list :id "terminal" :name "native-context-plugin"
           :config (list :services (vector '%terminal-session-service)))
     ;; Upstream's `sdk-minimal' row states `timeoutMs: 300000' (ten times this
     ;; provider's own 30000 default); the backend type is left at its default
     ;; spelling here because the port states it explicitly.  The row provides no
     ;; key of its own: the backend registers in the `terminals' service the row
     ;; above mounts, and the injection list is the services it reads.
     (list :id "terminal-bash" :name "native-context-plugin"
           :config (list :services (vector '%terminal-bash-service)
                         :provide nil
                         :config (list :backend-type "shell" :timeout-ms 300000)))
     ;; Upstream's `timer' row (`@deepseek-ai/cordis-plugin-timer').  Part of the
     ;; minimal bundle and this port has the plugin, so it is carried; nothing in
     ;; this tree injects the service, so the row adds a provider no other row
     ;; reads rather than a dependency.
     (list :id "timer" :name "native-context-plugin"
           :config (list :services (vector '%timer-service)))
     ;; Upstream's `sdk-minimal' row states all three: no harness identity, no
     ;; runtime context, and the deployment persona from `DSH_SYSTEM_PROMPT' or
     ;; its own sentence.  Without the config the row activated with every one of
     ;; them reversed.
     (list :id "system-prompt" :name "native-context-plugin"
           :config (list :services (vector '%system-prompt)
                         :config (list :include-harness-identity nil
                                       :include-runtime-context nil
                                       :persona-prefix (or (minimal-config-system-prompt view)
                                                           +default-persona-prefix+))))
     ;; The tool registry's prompt registry and optional capability seams are
     ;; constructor arguments the node resolves; this profile mounts the prompt
     ;; and sandbox-policy rows only, so the others degrade to NIL.
     (list :id "tool-runtime" :name "native-context-plugin"
           :config (list :services (vector '%tool-runtime)))
     (list :id "tool-executor-native" :name "native-context-plugin"
           :config (list :services (vector '%native-executor) :provide nil))
     ;; Upstream's `persistent-bash' row (`@deepseek-ai/dsh-tool-bash-persistent'),
     ;; carried here because the one turn a driver runs reaches the shell through
     ;; the `bash' tool; it consumes the `tools' and `terminals' services above.
     (list :id "persistent-bash" :name "native-context-plugin"
           :config (list :services (vector '%tool-bash-persistent-service)
                         :provide nil))
     (list :id "llm-runtime" :name "native-context-plugin"
           :config (list :services (vector '%llm-runtime)))
     ;; Upstream's `deepseek-llm-api-extensions' row.  Carried because
     ;; llm-deepseek reads the registry when it is present, as upstream's adapter
     ;; does; with no provider registered it answers the same empty field set the
     ;; adapter falls back to when the service is absent.
     (list :id "deepseek-llm-api-extensions" :name "native-context-plugin"
           :config (list :services (vector '%deepseek-llm-api-extensions)))
     (list :id "llm-deepseek" :name "native-context-plugin"
           :config (list :services (vector '%llm-deepseek)
                         :provide nil
                         :config
                         (append (list :api-key-env api-key-env
                                       ;; The transport seam.  A package-qualified
                                       ;; symbol is kept for the manifest/diff; the
                                       ;; constructor receives a function designator
                                       ;; and FUNCALL resolves it.
                                       :fetch 'eikonal.harness.util.http:http-request)
                                 (when protocol (list :protocol protocol))
                                 (when base-url (list :base-url base-url))
                                 ;; Upstream's `defaultContextWindow: Number(env
                                 ;; .DSH_CONTEXT_WINDOW ?? 1000000)'.
                                 (list :default-context-window
                                       (or (minimal-config-context-window view)
                                           +default-context-window+)))))
     (list :id "agent-loop" :name "native-context-plugin"
           :config (list :services (vector '%agent-loop-service)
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
