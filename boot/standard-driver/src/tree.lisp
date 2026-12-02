;;;; tree.lisp --- the standard mode's two faces as data
;;;;
;;;; The standard mode's composition is `packages/bundle/base/cordis.patch.yml'
;;;; (the host face) plus `packages/preset/agent-presets/presets/standard/
;;;; agent.cordis.yml' (the agent face).  Both are YAML overlays whose rows name
;;;; npm packages and whose `disabled' members are JavaScript expressions; a host
;;;; here mounts a configuration that is Lisp data and is read, never loaded, so
;;;; the rows are built in code and written to a file that
;;;; EIKONAL.HARNESS.NATIVE.HOST:MOUNT-TREE mounts as data; a hosted rule is
;;;; HOST:DEFINE-HOSTED-SERVICE and reads its dependencies with HOST:HOST-SERVICE.
;;;;
;;;; The one rule this file exists to state: **the host face is the base tree as
;;;; the mode bundle leaves it, not the base tree.**  `bundle/web-app` carries a
;;;; `disabled: true' block whose rows are exactly the per-session rows the agent
;;;; face re-mounts (the tools, the prompt section, the plan and compaction rows);
;;;; mounting both faces whole would provide each of those services twice and fail
;;;; every one of them with a duplicate-service error.  The reduction cut the
;;;; web-app bundle, so the driver states that block itself and takes the base
;;;; rows it does not disable.  See log.md §4.7.
;;;;
;;;; Differently from the original:
;;;;
;;;;   Rows name this port's plugins, not npm packages
;;;;     Each row's plugin is the name the port registers, taken from the
;;;;     registry a loaded image carries (log.md §4.7 lists the mapping).  A row
;;;;     whose upstream package has no plugin here, or whose `disabled' expression
;;;;     could only be true, is not carried and is listed in +OMITTED-*-ROWS+ with
;;;;     its reason.
;;;;   The `!!js' values are resolved by the driver, not by the loader
;;;;     Upstream evaluates `process.cwd()', `process.env', and `dshHomePath()' in
;;;;     the loader's expression scope.  This port resolves them once in
;;;;     RESOLVE-CONFIG, which is what a host states, and writes concrete strings
;;;;     into the file — the same reading the minimal driver records.
;;;;   The agent face's realm groups are mounted as plain groups
;;;;     `planning' and `compaction' carry `isolate:' maps so that several presets
;;;;     can be mounted at once, each with its own instance of the same service.
;;;;     The reduced driver mounts exactly one preset, so the group structure is
;;;;     kept — it is what the preset declares — and the realms are not, because
;;;;     there is no second instance for them to separate.  Nothing else in either
;;;;     face provides `planMode', `compaction', or `toolResultPruner', so the
;;;;     rows cannot collide in the root realm.
;;;;   The two cuts are not restated per row
;;;;     The delegation group and the workflow family are dropped whole, and their
;;;;     host rows with them; the disabled `skill-badge', `tool-ralph', and
;;;;     `tool-plugin-manager' rows are left out.  +OMITTED-*-ROWS+ names every one
;;;;     of them, so a reader can tell a deliberate omission from an oversight.

(in-package #:eikonal.harness.boot.standard-driver)

;;; ---------------------------------------------------------------------------
;;; Row construction
;;; ---------------------------------------------------------------------------

(defun row (id name &optional config &key inject)
  "One loader entry option plist.

CONFIG is omitted when absent, so a row without configuration is exactly what the
upstream bundle's bare `- id:' line is.  INJECT names the services the row's
activation must wait for; a native service reads host services from its rule, so
it states them here the way a plugin stated its own inject list."
  (append (list :id id :name name)
          (when config (list :config config))
          (when inject (list :inject inject))))

(defun group (id children &optional isolate)
  "One nested group entry holding CHILDREN, with ISOLATE as its realm map.

`group' is the name the port's loader registers its container plugin under; a
group's `:config' is the entry list it mounts rather than a plugin's settings.
ISOLATE is the alist of service name to T (or a label) the group's rows publish
into, which is what keeps two mounted presets from colliding on those names."
  (append (list :id id :name "group" :group t)
          (when isolate (list :isolate isolate))
          (list :config children)))

(alexandria:define-constant +default-persona-prefix+ "You are a coding agent powered by the {{model}} model."
  :test #'equalp
  :documentation "The persona text a tree states when its configuration names none.")

(defun persona-prefix (config)
  "The persona text for CONFIG: its `:PERSONA-PREFIX', else the default.

A deployment replaces the text per tree rather than editing the profile: the
host `system-prompt' row and the preset's `persona' row both read it, so they
cannot drift apart."
  (or (driver-config-persona-prefix (ensure-driver-config config))
      +default-persona-prefix+))

;;; ---------------------------------------------------------------------------
;;; The host face
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +omitted-host-rows+ '(("tool-plugin-manager" . "disabled: true in the base tree, the web-app bundle, and the agent face; only the web UI's plugin manager enables it")
    ("plugin-manager" . "no Cordis plugin in this port (the service library was retired on 2026-11-07), and upstream's row is disabled without profileContext")
    ("hmr" . "no file watcher in this port; a development-time tool")
    ("typert" . "the typed-RPC chain has no client after the webui cut")
    ("typert-loader" . "the typed-RPC chain has no client after the webui cut")
    ("typert-gateway" . "the typed-RPC chain has no client after the webui cut")
    ("session-query-sqlite" . "its seam is not ported and the shipped configuration never opens SQLite")
    ("session-telemetry-otel" . "its seam is not ported and the OTel SDK has no counterpart here")
    ("plugin-package-inventory-deepseek" . "the contribution enumerates an npm package graph this port does not have")
    ("llm-pi-ai" . "an adapter for a provider SDK this port does not carry; llm-deepseek is the shipped route")
    ("skill-badge" . "disabled: true in the base tree")
    ("tool-bash" . "owned by the agent face (the web-app bundle disables the host row)")
    ("tool-jobs" . "owned by the agent face")
    ("tool-fs" . "owned by the agent face")
    ("tool-fs-search" . "owned by the agent face")
    ("agent-instructions" . "owned by the agent face")
    ("skill-filesystem" . "owned by the agent face")
    ("tool-skill" . "owned by the agent face")
    ("command-goal" . "owned by the agent face")
    ("tool-goal" . "owned by the agent face")
    ("plan-mode" . "owned by the agent face")
    ("compaction-basic" . "owned by the agent face")
    ("command-compact" . "owned by the agent face")
    ("tool-result-pruner" . "owned by the agent face")
    ("tool-todo" . "owned by the agent face")
    ("tool-web" . "owned by the agent face")
    ("tool-pwsh" . "Windows only; this port does not target Windows")
    ("pwsh-sandbox" . "Windows only; this port does not target Windows")
    ("tool-ralph" . "disabled: true in the base tree, and the Ralph loop belongs to the cut workflow family")
    ("subagent" . "cut: the standard profile does not compose delegation")
    ("subagent-spawn-in-process" . "cut with the delegation family")
    ("subagent-fork-in-process" . "cut with the delegation family")
    ("tool-subagent-control" . "cut with the delegation family")
    ("tool-subagent-list-agents" . "cut with the delegation family")
    ("tool-subagent" . "cut with the delegation family")
    ("tool-subagent-fork" . "cut with the delegation family")
    ("workflow-ptc" . "cut by the standard profile; mountable as a row together with tool-workflow and the delegation family")
    ("tool-workflow" . "cut with the workflow family; mountable beside workflow-ptc"))
  :test #'equalp
  :documentation "Base-tree rows this driver does not mount, each with its reason.

The first group is unported or inapplicable here, the second belongs to the agent
face instead (the mode bundle disables the host row), and the third is cut by the
standard profile's reduction.")

(alexandria:define-constant +host-face-ids+ '("timer" "llm" "deepseek-llm-api-extensions" "agent" "session" "session-projection"
    "storage" "storage-json" "storage-domain" "subprocess" "sandbox" "sandbox-policy"
    "bash-sandbox" "approval" "permission" "shell-env" "settings" "credentials"
    "session-persistence-jsonl" "attachment-local" "session-log-deepseek"
    "session-title" "session-title-llm" "user-questions" "agent-default-model" "jobs"
    "llm-retry"
    "session-projection-cache" "fs-observation-policy" "fs-sandbox"
    "working-directory" "tool-working-directory" "skill" "commands"
    "command-feedback" "goal" "goal-round-driver" "token-meter" "image-offload"
    "session-checkpoint-policy" "spill-local" "spill-policy" "timeout-policy" "repeat-tool-reminder"
    "ptc-runtime" "web" "web-search-deepseek" "web-fetch-http" "mcp-resources"
    "agent-presets" "tools" "tool-executor-native"
    "system-prompt" "llm-deepseek" "agent-loop")
  :test #'equalp
  :documentation "The host-face row ids, in mount order.

Providers precede the consumers that inject them, which is also the order the
minimal driver's tree records: the registries and stores first, then the services
over them, then the tools and the loop.")

(defun host-rows (config)
  "The host face's rows for CONFIG.

CONFIG is a resolved driver configuration; see RESOLVE-CONFIG.  Every path, mode,
and route the upstream bundle computes with an expression is read from it here."
  (let* ((view (ensure-driver-config config))
         (home (driver-config-home view))
         (workspace (driver-config-workspace view))
         (mode (driver-config-permission-mode view))
         (approval (if (eq mode :danger-full-access) :never :ask))
         (provider (driver-config-provider view))
         (model (driver-config-model view))
         (api-key-env (driver-config-api-key-env view))
         (base-url (driver-config-base-url view)))
    (list
     (row "timer" "native-context-plugin"
          (list :services (vector :timer-service)
                :provide (list (cons :timer-service
                                     eikonal.harness.native.timer:+timer-service-name+))))
     (row "llm" "native-context-plugin"
          (list :services (vector :llm-runtime)
                :provide (list (cons :llm-runtime
                                     'eikonal.harness.native.llm:llm))))
     (row "deepseek-llm-api-extensions" "native-context-plugin"
          (list :services (vector :deepseek-llm-api-extensions-service)
                :provide (list (cons :deepseek-llm-api-extensions-service
                                     'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions))))
     (row "agent" "native-context-plugin"
          (list :services (vector :agent-registry)
                :provide (list (cons :agent-registry
                                     eikonal.harness.native.agent:+agents-service-name+)))
          :inject (list eikonal.harness.native.session-projection:+session-projections-service-name+))
     ;; The native session store through the service-bundle row.  The row states
     ;; the native keyword the hosted rule below constructs and maps it to the
     ;; key consumers resolve, +SESSIONS-SERVICE-NAME+.
     (row "session" "native-context-plugin"
          (list :services (vector :session-store)
                :provide (list (cons :session-store
                                     eikonal.harness.native.session:+sessions-service-name+))))
     (row "session-projection" "native-context-plugin"
          (list :services (vector :session-projection-registry)
                :provide (list (cons :session-projection-registry
                                     eikonal.harness.native.session-projection:+session-projections-service-name+))))
     (row "storage" "native-context-plugin"
          (list :services (vector :storage-hub)
                :provide (list (cons :storage-hub
                                     eikonal.harness.native.storage-protocol:+storage-service-name+))))
     (row "storage-json" "native-context-plugin"
          (list :services (vector :storage-json-service)
                :provide nil
                :config (list :root (join-path home "storages")))
          :inject (list eikonal.harness.native.storage-protocol:+storage-service-name+))
     (row "storage-domain" "native-context-plugin"
          (list :services (vector :storage-domain-service)
                :provide nil
                :config (list :backend "json"))
          :inject (list eikonal.harness.native.storage-protocol:+storage-service-name+
                        (eikonal.harness.native.storage-protocol:storage-backend-service-key "json")))
     (row "subprocess" "native-context-plugin"
          (list :services (vector :local-subprocess-runtime)
                :provide (list (cons :local-subprocess-runtime
                                     eikonal.harness.native.subprocess:+subprocess-service-name+))))
     ;; Upstream's `@deepseek-ai/dsh-sandbox-local' row.  The Linux/bwrap rung is
     ;; ported (EIKONAL.HARNESS.SANDBOX.SANDBOX-LOCAL); the row used to name the abstract
     ;; `sandbox-provider', which has no SANDBOX-CONFINE method at all, so every
     ;; `workspace-write' command died instead of being wrapped; a host that
     ;; cannot run bwrap still fails closed rather than running unconfined.  See
     ;; log.md §4.8.
     (row "sandbox" "native-context-plugin"
          (list :services (vector :local-sandbox-provider)
                :provide (list (cons :local-sandbox-provider
                                     eikonal.harness.native.sandbox:+sandbox-service-name+))))
     ;; EXTRA-ROOTS 是这一行在原始版本之外的成员：`workspace-write' 时除工作区
     ;; root 之外还允许写的绝对目录（eikonal 把 local-projects 放进来）。没有就
     ;; 整格不写 —— 成员缺失与空数组是两件事，和 :WORKSPACE-ROOT 的理由一样。
     (row "sandbox-policy" "native-context-plugin"
          (list :services (vector :sandbox-policy)
                :provide (list (cons :sandbox-policy
                                     eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+))
                :config (append (list :mode mode :workspace-root workspace)
                                (when (driver-config-extra-roots view)
                                  (list :extra-roots (driver-config-extra-roots view)))))
          :inject (list eikonal.harness.native.session-projection:+session-projections-service-name+))
     ;; Upstream carries `timeoutMs: 60000' here (bundle/base/cordis.patch.yml);
     ;; without it the executor's own 120000 default applied, which is twice the
     ;; command budget the standard profile states.  log.md §4.7 lists this row
     ;; among those that must spell their value out.
     (row "bash-sandbox" "native-context-plugin"
          (list :services (vector :sandbox-bash-executor)
                :provide (list (cons :sandbox-bash-executor
                                     eikonal.harness.native.shell:+shell-service-name+))
                :config (list :timeout-ms 60000))
          :inject (list eikonal.harness.native.subprocess:+subprocess-service-name+
                        eikonal.harness.native.sandbox:+sandbox-service-name+
                        eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+))
     (row "approval" "native-context-plugin"
          (list :services (vector :approval-service)
                :provide (list (cons :approval-service
                                     eikonal.harness.native.user-approval:+approval-service-name+))
                :config (list :policy approval))
          :inject (list eikonal.harness.native.session-projection:+session-projections-service-name+
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+))
     ;; log.md §4.7 lists this row's `presets' among the values the upstream bundle
     ;; states concretely.  Without them the plugin's own two-entry default applies,
     ;; and a `read-only' deployment -- which the sandbox-policy default already
     ;; selects, so `DSH_PERMISSION_MODE=read-only' is a supported mode -- matches
     ;; neither entry: the constructor refuses the row, and because the projection,
     ;; the session seed, and `/permission' are all registered after it, the whole
     ;; permission surface went missing instead of the row merely staying inactive.
     ;; The labels are the plugin's own, which are upstream's defaults; upstream's
     ;; bundle table states neither labels nor a read-only label.
     (row "permission" "native-context-plugin"
          (list :services (vector :permission-preset-service)
                :provide (list (cons :permission-preset-service
                                     eikonal.harness.native.permission-presets:+permission-presets-service-name+))
                :config (list :presets
                (list "read-only"
                      (list :sandbox :read-only :approval :ask)
                      "workspace-write"
                      (list :sandbox :workspace-write :approval :ask
                            :name "workspace-write"
                            :description "Write inside the workspace and permitted temporary directories; wider retries require approval.")
                      "danger-full-access"
                      (list :sandbox :danger-full-access :approval :never
                            :name "danger-full-access"
                            :description "Full file access without approval prompts."))))
          :inject (list eikonal.harness.native.shell:+shell-service-name+
                        eikonal.harness.native.user-approval:+approval-service-name+
                        eikonal.harness.native.session:+sessions-service-name+
                        eikonal.harness.native.session-projection:+session-projections-service-name+))
     (row "shell-env" "native-context-plugin"
          (list :services (vector :shell-env-service)
                :provide (list (cons :shell-env-service
                                     eikonal.harness.native.shell-env:+shell-env-service-name+))))
     ;; The file-backed provider is the native SETTINGS-FILE-SERVICE, provided under the
     ;; seam's one key (+SETTINGS-SERVICE-NAME+, this package's own SETTINGS symbol).
     (row "settings" "native-context-plugin"
          (list :services (vector :settings-service)
                :provide (list (cons :settings-service
                                     'eikonal.harness.native.settings:settings))))
     (row "credentials" "native-context-plugin"
          (list :services (vector :credentials-local-service)
                :provide (list (cons :credentials-local-service
                                     eikonal.harness.native.credentials:+credentials-service-name+))))
     (row "session-persistence-jsonl" "native-context-plugin"
          (list :services (vector :jsonl-session-persistence)
                :provide (list (cons :jsonl-session-persistence
                                     eikonal.harness.native.session-persistence:+session-persistence-service-name+))
                :config (list :root (join-path home "sessions"))))
     (row "attachment-local" "native-context-plugin"
          (list :services (vector :local-attachment-store)
                :provide (list (cons :local-attachment-store
                                     eikonal.harness.native.attachment:+attachments-service-name+))))
     (row "session-log-deepseek" "native-context-plugin"
          (list :services (vector :session-log-deepseek-service) :provide nil)
          :inject (list 'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions
                        eikonal.harness.native.session:+sessions-service-name+))
     (row "session-title" "native-context-plugin"
          (list :services (vector :session-title-service)
                :provide (list (cons :session-title-service
                                     eikonal.harness.native.session-title:+session-title-service-name+))
                :config (list :fallback-max-words 5 :fallback-max-bytes 40 :max-title-bytes 80))
          :inject (list eikonal.harness.native.session:+sessions-service-name+
                        eikonal.harness.native.session-projection:+session-projections-service-name+
                        eikonal.harness.native.agent:+agents-service-name+))
     (row "session-title-llm" "native-context-plugin"
          (list :services (vector :first-prompt-service) :provide nil
                :config (list :target-words 5 :target-cjk-characters 10
                              :max-input-bytes 4096 :max-output-tokens 64
                              :timeout-ms 60000))
          :inject (list eikonal.harness.native.session-title:+session-title-service-name+
                        'eikonal.harness.native.llm:llm
                        eikonal.harness.native.session:+sessions-service-name+))
     (row "user-questions" "native-context-plugin"
          (list :services (vector :user-question-service)
                :provide (list (cons :user-question-service
                                     eikonal.harness.native.user-questions:+user-questions-service-name+)))
          :inject (list eikonal.harness.native.agent:+agents-service-name+))
     (row "agent-default-model" "native-context-plugin"
          (list :services (vector :agent-default-model-service)
                :provide (list (cons :agent-default-model-service
                                     eikonal.harness.native.agent-default-model:+default-model-service-name+))
                :config (list :provider provider :model model))
          :inject (list 'eikonal.harness.native.settings:settings))
     (row "jobs" "native-context-plugin"
          (list :services (vector :local-job-registry)
                :provide (list (cons :local-job-registry
                                     eikonal.harness.native.jobs:+jobs-service-name+)))
          :inject (list eikonal.harness.native.agent:+agents-service-name+))
     ;; Upstream's base tree places this row after `jobs' and before `settings';
     ;; the driver's dependency order puts `settings' earlier, so the row keeps the
     ;; one neighbour it can.  It injects the agent registry and the projection
     ;; registry, both of which precede it here.
     (row "llm-retry" "native-context-plugin"
          (list :services (vector :llm-retry-service) :provide nil)
          :inject (list eikonal.harness.native.agent:+agents-service-name+
                        eikonal.harness.native.session-projection:+session-projections-service-name+))
     (row "session-projection-cache" "native-context-plugin"
          (list :services (vector :session-projection-cache-service)
                :provide (list (cons :session-projection-cache-service
                                     eikonal.harness.native.session-projection-cache:+session-projection-cache-service-name+))
                :config (list :write-every-events 200 :write-interval-ms 5000))
          :inject (list eikonal.harness.native.storage-domain:+storage-domain-service-name+
                        eikonal.harness.native.session-projection:+session-projections-service-name+
                        eikonal.harness.native.session:+sessions-service-name+))
     (row "fs-observation-policy" "native-context-plugin"
          (list :services (vector :fs-observation)
                :provide nil))
     (row "fs-sandbox" "native-context-plugin"
          (list :services (vector :sandboxed-file-system)
                :provide (list (cons :sandboxed-file-system
                                     eikonal.harness.native.fs:+fs-service-name+)))
          :inject (list eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+))
     ;; Upstream 0.2.x mounts the session working directory and its tool in the
     ;; shared base tree, ahead of the projections that fold it and the tools that
     ;; read it; both inject, so the order here is the file's, not a requirement.
     (row "working-directory" "native-context-plugin"
          (list :services (vector :working-directory-service)
                :provide (list (cons :working-directory-service
                                     eikonal.harness.native.working-directory:+working-directory-service-name+)))
          :inject (list eikonal.harness.native.fs:+fs-service-name+
                        eikonal.harness.native.session-projection:+session-projections-service-name+
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+))
     (row "tool-working-directory" "native-context-plugin"
          (list :services (vector :working-directory-tool) :provide nil)
          :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+
                        eikonal.harness.native.working-directory:+working-directory-service-name+))
     (row "skill" "native-context-plugin"
          (list :services (vector :skill-registry)
                :provide (list (cons :skill-registry
                                     eikonal.harness.native.skill:+skills-service-name+))))
     (row "commands" "native-context-plugin"
          (list :services (vector :command-runtime-service)
                :provide (list (cons :command-runtime-service
                                     eikonal.harness.native.commands:+commands-service-name+))))
     (row "command-feedback" "native-context-plugin"
          (list :services (vector :session-feedback-service :command-feedback-service)
                :provide (list (cons :session-feedback-service
                                     eikonal.harness.native.command-feedback:+session-feedback-service-name+)))
          :inject (list eikonal.harness.native.commands:+commands-service-name+
                        eikonal.harness.native.session:+sessions-service-name+))
     (row "goal" "native-context-plugin"
          (list :services (vector :goal-service)
                :provide (list (cons :goal-service
                                     eikonal.harness.native.goal:+goal-service-name+)))
          :inject (list eikonal.harness.native.agent:+agents-service-name+
                        eikonal.harness.native.session-projection:+session-projections-service-name+))
     (row "goal-round-driver" "native-context-plugin"
        (list :services (vector :goal-round-driver-service) :provide nil)
        :inject (list eikonal.harness.native.agent:+agents-service-name+
                      eikonal.harness.native.goal:+goal-service-name+
                      eikonal.harness.native.session:+sessions-service-name+))
     (row "token-meter" "native-context-plugin"
          (list :services (vector :token-meter-service)
                :provide (list (cons :token-meter-service
                                     eikonal.harness.native.token-meter:+token-meter-service-name+)))
          :inject (list eikonal.harness.native.session-projection:+session-projections-service-name+))
     (row "image-offload" "native-context-plugin"
          (list :services (vector :compaction-image-offload-service)
                :provide nil)
          :inject (list eikonal.harness.native.agent:+agents-service-name+
                        eikonal.harness.native.session:+sessions-service-name+))
     (row "session-checkpoint-policy" "native-context-plugin"
          (list :services (vector :checkpoint-policy) :provide nil)
          :inject (list 'eikonal.harness.native.llm:llm
                        eikonal.harness.native.session-persistence:+session-persistence-service-name+
                        eikonal.harness.native.session:+sessions-service-name+
                        eikonal.harness.native.tools:+tool-runtime-service-name+))
     ;; Upstream's `spill-local' row carries no config: the store then takes its
     ;; process-private temporary root, which that package's own comment gives as
     ;; the security default (a spilled tool result must not be readable by other
     ;; local users).  Pinning it under the home directory kept possibly-content
     ;; bearing spills there for the whole retention window instead.
     (row "spill-local" "native-context-plugin"
          (list :services (vector :local-spill-store)
                :provide (list (cons :local-spill-store
                                     eikonal.harness.native.spill:+spill-store-service-name+))))
     (row "spill-policy" "native-context-plugin"
          (list :services (vector :spill-policy-service)
                :provide nil
                :config (list :max-inline-tokens 200))
          :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+))
     (row "timeout-policy" "native-context-plugin"
          (list :services (vector :timeout-policy) :provide nil)
          :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+))
     (row "repeat-tool-reminder" "native-context-plugin"
          (list :services (vector :repeat-tool-reminder)
                :provide nil))
     (row "ptc-runtime" "native-context-plugin"
          (list :services (vector :ptc-runtime)
                :provide (list (cons :ptc-runtime
                                     eikonal.harness.native.ptc-runtime:+ptc-runtime-service-name+))))
     (row "web" "native-context-plugin"
          (list :services (vector :web-runtime)
                :provide (list (cons :web-runtime
                                     eikonal.harness.native.web:+web-service-name+))
                :config (list :search-provider "deepseek-official"
                              :fetch-provider "http")))
     (row "web-search-deepseek" "native-context-plugin"
          (list :services (vector :web-search-deepseek-service)
                :provide nil
                :config (list :api-key-env api-key-env))
          :inject (list eikonal.harness.native.web:+web-service-name+
                        eikonal.harness.native.agent:+agents-service-name+))
     (row "web-fetch-http" "native-context-plugin"
          (list :services (vector :web-fetch-http-service) :provide nil)
          :inject (list eikonal.harness.native.web:+web-service-name+))
     (row "mcp-resources" "native-context-plugin"
          (list :services (vector :mcp-resource-runtime-service) :provide nil)
          :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+))
     ;; The declarative preset registry.  Its default names the composition the
     ;; deployment ships; the preset rows themselves arrive with the split of the
     ;; agent face, which is still mounted at the root here (log §7.36).
     (row "agent-presets" "native-context-plugin"
          (list :services (vector :agent-presets-service)
                :provide (list (cons :agent-presets-service
                                     eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+))
                :config (list :default "standard"))
          :inject (list eikonal.harness.native.session-projection:+session-projections-service-name+))
     ;; The tool registry is the native service now.  Its prompt registry and its
     ;; four capability seams are constructor arguments the hosted rule resolves,
     ;; so the row injects each one the composition mounts; the row's `:provide'
     ;; entry maps the service's own name (`:TOOL-RUNTIME-SERVICE') onto
     ;; +TOOL-RUNTIME-SERVICE-NAME+, the key every consumer resolves.
     (row "tools" "native-context-plugin"
          (list :services (vector :tool-runtime-service)
                :provide (list (cons :tool-runtime-service
                                     eikonal.harness.native.tools:+tool-runtime-service-name+)))
          :inject (list eikonal.harness.native.system-prompt:+system-prompt-service-name+
                        eikonal.harness.native.ptc-runtime:+ptc-runtime-service-name+
                        eikonal.harness.native.user-approval:+approval-service-name+
                        eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+
                        eikonal.harness.native.working-directory:+working-directory-service-name+))
     ;; Execution form as a composition decision, as upstream's bundle states it.
     (row "tool-executor-native" "native-context-plugin"
          (list :services (vector :native-executor) :provide nil)
          :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+))
     ;; The persona text travels here rather than on the agent face's `persona'
     ;; row: `persona' registers the `deployment:persona-prefix' prompt section,
     ;; which this row owns, and the preset comment says the row exists to
     ;; *shadow* the deployment default inside the preset's own scope.  A driver
     ;; that mounts one preset at the root has no such scope, so the deployment
     ;; row carries the text — which is exactly what the mode bundle does.
     (row "system-prompt" "native-context-plugin"
          (list :services (vector :system-prompt)
                :provide (list (cons :system-prompt
                                     eikonal.harness.native.system-prompt:+system-prompt-service-name+))
                ;; 0.2.x keeps the persona prefix only: the working directory
                ;; reaches the model as required runtime context from the service
                ;; above, and the `cwd' prompt variable no longer exists.
                :config (list :persona-prefix (persona-prefix config))))
     (row "llm-deepseek" "native-context-plugin"
          (list :services (vector :llm-deepseek-service)
                :provide nil
                :config
                (append (list :api-key-env api-key-env
                              ;; The transport seam.  A package-qualified symbol,
                              ;; not a function: the tree is read back from a data
                              ;; file.
                              :fetch 'eikonal.harness.util.http:http-request)
                        (when base-url (list :base-url base-url))))
          :inject (list 'eikonal.harness.native.llm:llm))
     (row "agent-loop" "native-context-plugin"
          (list :services (vector :agent-loop-service)
                :provide (list (cons :agent-loop-service
                                     eikonal.harness.native.agent-loop:+agent-loop-service-name+))
                :config (list :agents #()))
          :inject (list eikonal.harness.native.agent:+agents-service-name+
                        eikonal.harness.native.session:+sessions-service-name+
                        eikonal.harness.native.tools:+tool-runtime-service-name+
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+
                        eikonal.harness.native.session-projection:+session-projections-service-name+)))))

(defun flatten-rows (rows)
  "ROWS with every container kept beside the rows it holds, in mount order.

A group is an entry in the loader's tree, and so is the `agent-preset' row whose
`:plugins' config holds the agent face: both are part of what the driver declares,
so flattening counts the container and its children alike."
  (loop for entry in rows
        append (let ((children
                       (cond ((getf entry :group) (getf entry :config))
                             ((getf (getf entry :config) :plugins)
                              (coerce (getf (getf entry :config) :plugins) 'list))
                             ;; A service-bundle row keeps the declared payload
                             ;; one level deeper; the preset's child rows live at
                             ;; `:config :config :plugins'.
                             ((getf (getf (getf entry :config) :config) :plugins)
                              (coerce (getf (getf (getf entry :config) :config) :plugins)
                                      'list)))))
                 (if children
                     (cons entry (flatten-rows children))
                     (list entry)))))

;;; ---------------------------------------------------------------------------
;;; The agent face
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +omitted-agent-rows+ '(("persona" . "the deployment persona section is owned by the host `system-prompt' row, which carries the same text; the preset's row shadows it per scope, and this driver mounts one preset at the root")
    ("delegation" . "cut: the standard profile does not compose delegation, and the workflow family mounts on its seam")
    ("tool-subagent-control" . "cut with the delegation group")
    ("tool-subagent-list-agents" . "cut with the delegation group")
    ("tool-subagent" . "cut with the delegation group")
    ("tool-subagent-fork" . "cut with the delegation group")
    ("tool-subagent-codex" . "cut with the delegation group")
    ("tool-subagent-claude-code" . "cut with the delegation group")
    ("workflow-ptc" . "cut with the delegation group")
    ("tool-workflow" . "cut with the delegation group")
    ("tool-ralph" . "cut with the delegation group")
    ("tool-plugin-manager" . "disabled: true in the preset itself")
    ("tool-pwsh" . "Windows only; this port does not target Windows"))
  :test #'equalp
  :documentation "Agent-face rows this driver does not mount, each with its reason.")

(alexandria:define-constant +agent-face-ids+ '("agent-instructions" "tool-bash" "tool-fs" "tool-fs-search" "tool-jobs"
    "skill-filesystem" "tool-skill" "command-goal" "tool-goal" "planning" "compaction"
    "tool-ask-user" "tool-todo" "tool-web" "present")
  :test #'equalp
  :documentation "The agent-face row ids, in mount order; `planning' and `compaction' are groups.")

(defparameter +persona-prefix+ +default-persona-prefix+
  "The default persona text the standard preset states for its own scope.

Kept as the public spelling; a tree can replace it through CONFIG's
`:PERSONA-PREFIX' (see PERSONA-PREFIX).")

(defun %row-provided-keys (row)
  "The service keys ROW publishes, read from its bundle's `:PROVIDE' spec.

The host face states each provider as `(native-key . consumer-key)' pairs; a bare
name publishes under itself, and `:ALL'/NIL state nothing extra.  A group row's
`:CONFIG' is its child-entry list, not a plugin config, so it publishes nothing."
  (when (getf row :group)
    (return-from %row-provided-keys '()))
  (let ((spec (getf (getf row :config) :provide)))
    (cond
      ((null spec) '())
      ((eq spec :all) '())
      ((listp spec)
       (loop for item in spec
             if (consp item) collect (cdr item)
             else collect item))
      (t (list spec)))))

(defun agent-face-dependencies (config)
  "The services outside the preset that the preset's rows inject.

The agent face mounts as its own host tree, and the native loader settles one
tree at a time: a row that reads a service while the root tree is still mounting
would stay pending forever.  The preset row therefore states the union of its
children's injections, so the root tree (and any extra row a host appended)
settles before the preset's tree is created.  Names the preset itself provides
(`compaction', `tool-result-pruner') are filtered out: they would make the preset
row wait on itself."
  (let ((names '())
        (provided '()))
    (labels ((scan (rows)
               (dolist (row rows)
                 (dolist (name (getf row :inject))
                   (pushnew name names :test #'equal))
                 (dolist (key (%row-provided-keys row))
                   (pushnew key provided :test #'equal))
                 (when (getf row :group)
                   (scan (getf row :config))))))
      (scan (agent-rows config)))
    (set-difference (nreverse names) provided :test #'equal)))

(defun preset-rows (config)
  "The standard preset's declaration row.

0.2.1 folds the agent face into one `agent-preset' row: the face's rows become the
row's `config.plugins', and the persona text returns to the preset's own `persona'
row, which is what shadows the deployment default inside the preset's scope."
  (list
   ;; The plugin registers under its own symbol name, which is what the loader's
   ;; table lookup hyphenates.
   (row "preset-standard" "native-context-plugin"
        (list :services (vector :agent-preset-integration-service)
              :provide nil
              :config (list :id "standard"
                            :order 1
                            :plugins (coerce (append (list (row "persona" "native-context-plugin"
                                                                (list :services (vector :persona-service)
                                                                      :provide nil
                                                                      :config (list :prefix (persona-prefix config)))
                                                                :inject (list eikonal.harness.native.system-prompt:+system-prompt-service-name+)))
                                             (agent-rows config))
                             'vector)))
        :inject (let ((names (list eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)))
                  (dolist (name (agent-face-dependencies config))
                    (pushnew name names :test #'equal))
                  names))))

;;; ---------------------------------------------------------------------------
;;; The native tool registry
;;; ---------------------------------------------------------------------------
;;; The `tools' row mounts TOOL-RUNTIME-SERVICE through its hosted rule.  Its prompt
;;; registry is required; its four capability seams are optional constructor
;;; arguments, and a composition that mounts none of them keeps the documented
;;; degrade.  The rule lives here because it is composition knowledge: the driver
;;; knows which rows provide the seams and the native service deliberately does
;;; not look them up.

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

;;; ---------------------------------------------------------------------------
;;; The native todo service
;;; ---------------------------------------------------------------------------
;;; The standard profile's `tool-todo' row mounts the native service through its
;;; hosted rule.  The rule lives here because it is composition knowledge: the
;;; driver knows which container provides the registry and the projection
;;; registry, and the native service deliberately does not.

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.web-search-deepseek:web-search-deepseek-service (host config)
  :context host
  :web (eikonal.harness.native.host:host-service
        host eikonal.harness.native.web:+web-service-name+)
  :credentials (handler-case
                   (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.credentials:+credentials-service-name+)
                 (error () nil))
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.web-fetch-http:web-fetch-http-service (host config)
  :context host
  :web (eikonal.harness.native.host:host-service
        host eikonal.harness.native.web:+web-service-name+)
  :configuration config)

(defun host-subagent-services (host)
  "The SUBAGENT-SERVICES bundle HOST mounts, for the native delegation family.

A native service takes its collaborators as constructor arguments, so the tree
reads them here rather than leaving the seam to resolve services out of the
context.  An absent optional service is NIL, which is the seam's documented
degrade."
  (flet ((lookup (name)
           (handler-case
               (eikonal.harness.native.host:host-service host name)
             (error () nil))))
    (eikonal.harness.native.subagent:make-subagent-services
     :settings (lookup 'eikonal.harness.native.settings:settings)
     :agents (lookup eikonal.harness.native.agent:+agents-service-name+)
     :sessions (lookup eikonal.harness.native.session:+sessions-service-name+)
     :tool-runtime (lookup eikonal.harness.native.tools:+tool-runtime-service-name+)
     :system-prompt (lookup eikonal.harness.native.system-prompt:+system-prompt-service-name+)
     :agent-presets (lookup eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)
     :permission-presets (lookup eikonal.harness.native.permission-presets:+permission-presets-service-name+)
     :sandbox-policy (lookup eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
     :approval (lookup eikonal.harness.native.user-approval:+approval-service-name+)
     :attachments (lookup eikonal.harness.native.attachment:+attachments-service-name+)
     :working-directory (lookup eikonal.harness.native.working-directory:+working-directory-service-name+)
     :persistence (lookup eikonal.harness.native.session-persistence:+session-persistence-service-name+)
     :session-query (lookup eikonal.harness.native.subagent:+session-query-service-name+)
     :projection-cache (lookup eikonal.harness.native.session-projection-cache:+session-projection-cache-service-name+)
     :projections (lookup eikonal.harness.native.session-projection:+session-projections-service-name+)
     :llm (lookup 'eikonal.harness.native.llm:llm)
     :jobs (lookup eikonal.harness.native.jobs:+jobs-service-name+))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.subagent:subagent-runtime (host config)
  :context host
  :services (host-subagent-services host)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-subagent:tool-subagent-service (host config)
  :context host
  :services (host-subagent-services host)
  :tools (eikonal.harness.native.host:host-service
          host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :subagents (eikonal.harness.native.host:host-service
              host eikonal.harness.native.subagent:+subagents-service-name+)
  :prompts (eikonal.harness.native.host:host-service
            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :settings (handler-case
                (eikonal.harness.native.host:host-service
                 host eikonal.harness.native.tool-subagent:+subagent-model-selection-service-name+)
              (error () nil))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-subagent:subagent-model-selection-config (host config)
  :context host
  :settings (handler-case
                (eikonal.harness.native.host:host-service
                 host 'eikonal.harness.native.settings:settings)
              (error () nil))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-subagent-control:tool-subagent-control-service (host config)
  :context host
  :tools (eikonal.harness.native.host:host-service
          host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :subagents (eikonal.harness.native.host:host-service
              host eikonal.harness.native.subagent:+subagents-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-subagent-control:tool-subagent-list-agents-service (host config)
  :context host
  :tools (eikonal.harness.native.host:host-service
          host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :subagents (eikonal.harness.native.host:host-service
              host eikonal.harness.native.subagent:+subagents-service-name+)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.subagent-fork-in-process:subagent-fork-in-process-service (host config)
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.subagent:+subagents-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.subagent-spawn-in-process:subagent-spawn-in-process-service (host config)
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.subagent:+subagents-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.user-approval:approval-service (host config)
  :context host
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :system-prompt (handler-case
                     (eikonal.harness.native.host:host-service
                      host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                   (error () nil))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.timer:timer-service (host config)
  :context host)

;; The store takes no host service — the context that owns a session arrives as
;; an explicit argument to every entry point — so the rule names the class alone.
(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session:session-store (host config))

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
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :settings (handler-case
                (eikonal.harness.native.host:host-service
                 host 'eikonal.harness.native.settings:settings)
              (error () nil))
  :persistence (handler-case
                   (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.session-persistence:+session-persistence-service-name+)
                 (error () nil)))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions-service
    (host config)
  :context host)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent:agent-registry (host config)
  :context host
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-preset-integration:agent-preset-integration-service
    (host config)
  :context host
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-preset-registry:agent-presets-service (host config)
  :context host
  :configuration config
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.plan-mode:plan-mode-controller (host config)
  :context host
  :tools (eikonal.harness.native.host:host-service
          host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :prompts (eikonal.harness.native.host:host-service
            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :agents (handler-case
              (eikonal.harness.native.host:host-service
               host eikonal.harness.native.agent:+agents-service-name+)
            (error () nil))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.system-prompt:system-prompt (host config)
  :context host
  :configuration config
  :emit (eikonal.harness.native.host:emitter-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.permission-presets:permission-preset-service (host config)
  :context host
  :shell (eikonal.harness.native.host:host-service
          host eikonal.harness.native.shell:+shell-service-name+)
  :approval (eikonal.harness.native.host:host-service
             host eikonal.harness.native.user-approval:+approval-service-name+)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :settings (handler-case
                (eikonal.harness.native.host:host-service
                 host 'eikonal.harness.native.settings:settings)
              (error () nil))
  :commands (handler-case
                (eikonal.harness.native.host:host-service
                 host 'eikonal.harness.native.commands:+commands-service-name+)
              (error () nil))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.token-meter:token-meter-service (host config)
  :context host
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :llm (handler-case
           (eikonal.harness.native.host:host-service
            host 'eikonal.harness.native.llm:llm)
         (error () nil))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-default-model:agent-default-model-service (host config)
  :context host
  :settings (handler-case
                (eikonal.harness.native.host:host-service
                 host 'eikonal.harness.native.settings:settings)
              (error () nil))
  :configuration config)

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

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :ptc-runtime)) host config)
  "The PTC runtime seam has no construction dependencies."
  (declare (ignore name host config))
  (eikonal.harness.native.ptc-runtime:make-ptc-runtime))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.goal:goal-service (host config)
  :context host
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :on (eikonal.harness.native.host:listener-capability host)
  :emit (eikonal.harness.native.host:emitter-capability host)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.skill:skill-registry (host config)
  :context host
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.llm:llm-runtime (host config)
  :context host
  :attachments (handler-case
                   (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.attachment:+attachments-service-name+)
                 (error () nil))
  :filesystem (handler-case
                  (eikonal.harness.native.host:host-service
                   host eikonal.harness.native.fs:+fs-service-name+)
                (error () nil)))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-persistence-jsonl:jsonl-session-persistence (host config)
  :context host
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.llm-deepseek:llm-deepseek-service (host config)
  :context host
  :configuration config
  :fetch (getf config :fetch)
  :settings (handler-case
                (eikonal.harness.native.host:host-service
                 host 'eikonal.harness.native.settings:settings)
              (error () nil))
  :credentials (handler-case
                   (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.credentials:+credentials-service-name+)
                 (error () nil))
  :extensions (handler-case
                  (eikonal.harness.native.host:host-service
                   host 'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions)
                (error () nil))
  :attachments (handler-case
                   (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.attachment:+attachments-service-name+)
                 (error () nil))
  :fs (handler-case
          (eikonal.harness.native.host:host-service
           host eikonal.harness.native.fs:+fs-service-name+)
        (error () nil)))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :sandboxed-file-system)) host config)
  "The sandboxed filesystem composes a private base backend; the row's own config
is the base's, so the service resolves relative paths exactly as the ported
provider did."
  (declare (ignore name))
  (eikonal.harness.native.fs-sandbox:make-sandboxed-file-system
   :base (make-instance 'eikonal.harness.native.fs-local:local-file-system
                        :name :fs-local-base
                        :config (eikonal.harness.native.fs-local:validate-config config))
   :sandbox-policy (eikonal.harness.native.host:host-service
                    host
                    eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
   :configuration config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.bash-sandbox:sandbox-bash-executor (host config)
  :subprocess (eikonal.harness.native.host:host-service
               host eikonal.harness.native.subprocess:+subprocess-service-name+)
  :sandbox (eikonal.harness.native.host:host-service
            host eikonal.harness.native.sandbox:+sandbox-service-name+)
  :sandbox-policy (eikonal.harness.native.host:host-service
                   host eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.jobs-local:local-job-registry (host config)
  :configuration config
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :local-subprocess-runtime)) host config)
  "The local subprocess backend has no configuration."
  (declare (ignore name host config))
  (eikonal.harness.native.subprocess-local:make-local-subprocess-runtime))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.credentials-local:credentials-local-service (host config)
  :context host
  :configuration config)

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :local-sandbox-provider)) host config)
  "The local sandbox provider needs only its configuration; it registers nothing
and confines through the seam generic."
  (declare (ignore name))
  (eikonal.harness.native.sandbox-local:make-local-sandbox-provider
   :configuration config))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :settings-service)) host config)
  "The file-backed settings provider registers itself as `settings-service`, so
the row's service entry and the rule name are that key while the class is the file
provider."
  (declare (ignore name))
  (eikonal.harness.native.settings:make-settings-file-service
   :context host :configuration config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.web:web-runtime (host config)
  :context host
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-instructions:agent-instructions-service (host config)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :filesystem (handler-case
                  (eikonal.harness.native.host:host-service
                   host eikonal.harness.native.fs:+fs-service-name+)
                (error () nil))
  :on (eikonal.harness.native.host:listener-capability host)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.mcp-resources:mcp-resource-runtime-service (host config)
  :context host
  :services
  (list :tools
        (eikonal.harness.native.host:host-service
         host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :prompts
        (handler-case
            (eikonal.harness.native.host:host-service
             host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
          (error () nil)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.skill-filesystem:skill-filesystem-service (host config)
  :context host
  :services
  (list :skills (eikonal.harness.native.host:host-service
                 host eikonal.harness.native.skill:+skills-service-name+)
        :fs (handler-case
                (eikonal.harness.native.host:host-service
                 host eikonal.harness.native.fs:+fs-service-name+)
              (error () nil))
        :on (eikonal.harness.native.host:listener-capability host)
        :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
                (lambda (control &rest arguments)
                  (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.storage-domain:storage-domain-service (host config)
  :hub (eikonal.harness.native.host:host-service
        host eikonal.harness.native.storage-protocol:+storage-service-name+)
  :configuration config
  :provide (lambda (key value) (eikonal.harness.native.host:context-provide host key value))
  :emit (eikonal.harness.native.host:emitter-capability host)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :log-error (let ((logger (eikonal.harness.native.host:context-logger host)))
               (lambda (control &rest arguments)
                 (apply #'eikonal.harness.native.host:logger-error logger control arguments))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.spill-local:local-spill-store (host config)
  :configuration config
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.user-questions:user-question-service (host config)
  :context host
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.spill-policy:spill-policy-service (host config)
  :services
  (list :tools (eikonal.harness.native.host:host-service
                host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :spill-store (handler-case
                         (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.spill:+spill-store-service-name+)
                       (error () nil))
        :llm (handler-case
                 (eikonal.harness.native.host:host-service
                  host 'eikonal.harness.native.llm:llm)
               (error () nil))
        :attachments (handler-case
                         (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.attachment:+attachments-service-name+)
                       (error () nil))
        :fs (handler-case
                (eikonal.harness.native.host:host-service
                 host eikonal.harness.native.fs:+fs-service-name+)
              (error () nil))
        :on (eikonal.harness.native.host:listener-capability host)
        :on-prepend (lambda (name handler)
                      (eikonal.harness.native.host:context-on host name handler :prepend t))
        :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
                (lambda (control &rest arguments)
                  (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.goal-round-driver:goal-round-driver-service (host config)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :goals (eikonal.harness.native.host:host-service
          host eikonal.harness.native.goal:+goal-service-name+)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :on (eikonal.harness.native.host:listener-capability host)
  :logger (eikonal.harness.native.host:context-logger host)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.command-feedback:session-feedback-service (host config)
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.command-feedback:command-feedback-service (host config)
  :context host
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.commands:+commands-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.workflow-ptc:workflow-ptc (host config)
  :configuration config
  ;; The delegation family is optional: an engine with no subagent runtime still
  ;; mounts, and a deployment that supplies one gets the default child runner.
  :subagents (handler-case
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.subagent:+subagents-service-name+)
               (error () nil))
  :emitter (lambda (name &rest arguments)
             ;; The engine names an event with its wire string; an event listener
             ;; subscribes to the uppercase keyword, which is the conversion the
             ;; source's workflow-emit-event performed before ctx.emit.
             (apply #'eikonal.harness.native.host:context-parallel host
                    (intern (string-upcase name) :keyword)
                    arguments))
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-workflow:tool-workflow-service (host config)
  :context host
  :services (list
             :tools (eikonal.harness.native.host:host-service
                     host eikonal.harness.native.tools:+tool-runtime-service-name+)
             :prompts (eikonal.harness.native.host:host-service
                       host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
             ;; The seam's own key constant, authored by the native workflow package.
             :engine (eikonal.harness.native.host:host-service
                      host eikonal.harness.native.workflow:+workflow-engine-service-name+))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.storage-json:storage-json-service (host config)
  :hub (eikonal.harness.native.host:host-service
        host eikonal.harness.native.storage-protocol:+storage-service-name+)
  :provide (lambda (key value) (eikonal.harness.native.host:context-provide host key value))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.shell-env:shell-env-service (host config)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-bash:tool-bash-service (host config)
  :context host
  :services
  (list :tools (eikonal.harness.native.host:host-service
                host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :prompts (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
        :shell (eikonal.harness.native.host:host-service
                host eikonal.harness.native.shell:+shell-service-name+)
        :shell-env (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.shell-env:+shell-env-service-name+)
        :sandbox-policy (handler-case
                            (eikonal.harness.native.host:host-service
                             host eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                          (error () nil))
        :jobs (handler-case
                  (eikonal.harness.native.host:host-service
                   host eikonal.harness.native.jobs:+jobs-service-name+)
                (error () nil))
        :approval (handler-case
                      (eikonal.harness.native.host:host-service
                       host eikonal.harness.native.user-approval:+approval-service-name+)
                    (error () nil)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.commands:command-runtime-service (host config)
  :context host
  :attachments (lambda ()
                 (handler-case
                     (eikonal.harness.native.host:host-service
                      host eikonal.harness.native.attachment:+attachments-service-name+)
                   (error () nil)))
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-fs-search:tool-fs-search-service (host config)
  :context host
  :services
  (list :tools (eikonal.harness.native.host:host-service
                host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :prompts (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
        :subprocess (eikonal.harness.native.host:host-service
                     host eikonal.harness.native.subprocess:+subprocess-service-name+)
        :spill (handler-case
                   (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.spill:+spill-store-service-name+)
                 (error () nil)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-fs:tool-fs-service (host config)
  :context host
  :services
  (list :tools (eikonal.harness.native.host:host-service
                host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :prompts (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
        :fs (eikonal.harness.native.host:host-service
             host eikonal.harness.native.fs:+fs-service-name+)
        :working-directory (eikonal.harness.native.host:host-service
                            host eikonal.harness.native.working-directory:+working-directory-service-name+)
        :attachments (handler-case (eikonal.harness.native.host:host-service
                                    host eikonal.harness.native.attachment:+attachments-service-name+)
                       (error () nil))
        :sandbox-policy (handler-case (eikonal.harness.native.host:host-service
                                       host eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                          (error () nil))
        :approval (handler-case (eikonal.harness.native.host:host-service
                                 host eikonal.harness.native.user-approval:+approval-service-name+)
                    (error () nil))
        :llm (handler-case (eikonal.harness.native.host:host-service
                            host 'eikonal.harness.native.llm:llm)
               (error () nil)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-title:session-title-service (host config)
  :context host
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :on (eikonal.harness.native.host:listener-capability host)
  :on-prepend (lambda (name handler)
                (eikonal.harness.native.host:context-on host name handler :prepend t :global t))
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.compaction-image-offload:compaction-image-offload-service (host config)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :context host
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.compaction-tool-result-pruner:tool-result-pruner (host config)
  :estimate-message
  (let ((meter (eikonal.harness.native.host:host-service
                host eikonal.harness.native.compaction-basic:+token-meter-service-name+)))
    (lambda (message)
      (eikonal.harness.native.compaction-basic:token-meter-estimate-message
       meter message)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-projection:session-projection-registry (host config)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.compaction-basic:basic-compaction-engine (host config)
  :llm (eikonal.harness.native.host:host-service
        host 'eikonal.harness.native.llm:llm)
  :meter (eikonal.harness.native.host:host-service
          host eikonal.harness.native.compaction-basic:+token-meter-service-name+)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :pruner (lambda ()
            (handler-case
                (eikonal.harness.native.host:host-service
                 host eikonal.harness.native.compaction-tool-result-pruner:+tool-result-pruner-service-name+)
              (error () nil)))
  :on (eikonal.harness.native.host:listener-capability host)
  :on-prepend (lambda (name handler)
                (eikonal.harness.native.host:context-on host name handler :prepend t))
  :log (let ((logger (eikonal.harness.native.host:context-logger host)))
         (lambda (control &rest arguments)
           (apply #'eikonal.harness.native.host:logger-info logger control arguments)))
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :recover (lambda (payload)
             (eikonal.harness.native.host:context-waterfall
              host 'compaction/summary-error payload
              (lambda (&rest ignored)
                (declare (ignore ignored))
                nil)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.attachment-local:local-attachment-store (host config)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.working-directory:working-directory-service (host config)
  :context host
  :filesystem (eikonal.harness.native.host:host-service
               host eikonal.harness.native.fs:+fs-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :prompts (eikonal.harness.native.host:host-service
            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-projection-cache:session-projection-cache-service (host config)
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :facility (eikonal.harness.native.host:host-service
             host eikonal.harness.native.storage-domain:+storage-domain-service-name+)
  :on (eikonal.harness.native.host:listener-capability host)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-log-deepseek:session-log-deepseek-service (host config)
  :context host
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-web:tool-web-service (host config)
  :context host
  :services (list :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+)
                  :web (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.web:+web-service-name+)
                  :prompts (eikonal.harness.native.host:host-service
                            host eikonal.harness.native.system-prompt:+system-prompt-service-name+))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-skill:tool-skill-service (host config)
  :context host
  :services (list :agents (eikonal.harness.native.host:host-service
                           host eikonal.harness.native.agent:+agents-service-name+)
                  :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+)
                  :skills (eikonal.harness.native.host:host-service
                           host eikonal.harness.native.skill:+skills-service-name+))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-jobs:tool-jobs-service (host config)
  :context host
  :services (list :jobs (eikonal.harness.native.host:host-service
                         host eikonal.harness.native.jobs:+jobs-service-name+)
                  :prompts (eikonal.harness.native.host:host-service
                            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                  :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-title-first-prompt-llm:first-prompt-service (host config)
  :context host
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.llm-retry:llm-retry-service (host config)
  :context host
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :logger (eikonal.harness.native.host:context-logger host)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.command-compact:command-compact-service (host config)
  :context host
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.commands:+commands-service-name+)
  :compaction (eikonal.harness.native.host:host-service
               host eikonal.harness.native.compaction:+compaction-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.persona:persona-service (host config)
  :context host
  :prompts (eikonal.harness.native.host:host-service
            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-present:present-tool-service (host config)
  :context host
  :services (list :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+)
                  :fs (eikonal.harness.native.host:host-service
                       host eikonal.harness.native.fs:+fs-service-name+)
                  :agents (eikonal.harness.native.host:host-service
                           host eikonal.harness.native.agent:+agents-service-name+))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-goal:goal-tool-service (host config)
  :context host
  :services (list :agents (eikonal.harness.native.host:host-service
                           host eikonal.harness.native.agent:+agents-service-name+)
                  :goal (eikonal.harness.native.host:host-service
                         host eikonal.harness.native.goal:+goal-service-name+)
                  :projections (eikonal.harness.native.host:host-service
                                host eikonal.harness.native.session-projection:+session-projections-service-name+)
                  :prompts (eikonal.harness.native.host:host-service
                            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                  :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.command-goal:command-goal-service (host config)
  :context host
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.commands:+commands-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-ask-user:ask-user-tool-service (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :context host
  :questions (eikonal.harness.native.host:host-service
              host eikonal.harness.native.user-questions:+user-questions-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-working-directory:working-directory-tool (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :context host
  :directory (eikonal.harness.native.host:host-service
              host eikonal.harness.native.working-directory:+working-directory-service-name+)
  :configuration (eikonal.harness.native.tool-working-directory:make-working-directory-tool-config
                  config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.storage:storage-hub (host config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.checkpoint-policy:checkpoint-policy (host config)
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-executor:native-executor (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.repeat-tool-reminder:repeat-tool-reminder (host config)
  :on (eikonal.harness.native.host:listener-capability host)
  :config config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.timeout-policy:timeout-policy (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.fs-observation:fs-observation (host config)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-todo:todo-tool (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :projections (eikonal.harness.native.host:context-get
                (eikonal.harness.native.host:context-root host)
                eikonal.harness.native.session-projection:+session-projections-service-name+)
  :context host
  :configuration (eikonal.harness.native.tool-todo:make-todo-config config))

(defun native-todo-row ()
  "The `tool-todo' row: the native service mounted as a service bundle.

The row's config is the bundle payload: SERVICES names the native keyword the
hosted rule above constructs, and CONFIG is what that rule hands the service's
configuration object."
  (row "tool-todo" "native-context-plugin"
       (list :services (vector :todo-tool)
             ;; The tool registers itself with the registries; nothing needs the
             ;; service object from the surrounding tree, and a preset refuses
             ;; services that are not in an isolate realm.
             :provide nil
             :config (list :max-items 100
                           :allow-parallel-in-progress t))
       :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+
                     eikonal.harness.native.session-projection:+session-projections-service-name+)))

(defun agent-rows (config)
  "The agent face's rows for CONFIG.

CONFIG is accepted so a deployment-specific value has one home if a row ever needs
one; every row of the standard preset is the same for every deployment."
  (declare (ignore config))
  (list
   (row "agent-instructions" "native-context-plugin"
        (list :services (vector :agent-instructions-service)
              :provide nil
              :config (list :max-bytes 65536))
        :inject eikonal.harness.native.agent-instructions:+injects+)
   (row "tool-bash" "native-context-plugin"
        (list :services (vector :tool-bash-service) :provide nil)
        :inject eikonal.harness.native.tool-bash:+tool-bash-inject+)
   (row "tool-fs" "native-context-plugin"
        (list :services (vector :tool-fs-service) :provide nil)
        :inject eikonal.harness.native.tool-fs:+tool-fs-inject+)
   (row "tool-fs-search" "native-context-plugin"
        (list :services (vector :tool-fs-search-service) :provide nil
              :config (list :sample-over-cap-glob-results nil))
        :inject eikonal.harness.native.tool-fs-search:+tool-fs-search-inject+)
   (row "tool-jobs" "native-context-plugin"
        (list :services (vector :tool-jobs-service) :provide nil)
        :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+
                      eikonal.harness.native.jobs:+jobs-service-name+
                      eikonal.harness.native.system-prompt:+system-prompt-service-name+))
   (row "skill-filesystem" "native-context-plugin"
        (list :services (vector :skill-filesystem-service) :provide nil)
        :inject eikonal.harness.native.skill-filesystem:+injects+)
   (row "tool-skill" "native-context-plugin"
        (list :services (vector :tool-skill-service) :provide nil)
        :inject (list eikonal.harness.native.agent:+agents-service-name+
                      eikonal.harness.native.tools:+tool-runtime-service-name+
                      eikonal.harness.native.skill:+skills-service-name+))
   (row "command-goal" "native-context-plugin"
        (list :services (vector :command-goal-service) :provide nil)
        :inject (list eikonal.harness.native.commands:+commands-service-name+
                      eikonal.harness.native.goal:+goal-service-name+))
   (row "tool-goal" "native-context-plugin"
        (list :services (vector :goal-tool-service) :provide nil)
        :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+
                      eikonal.harness.native.system-prompt:+system-prompt-service-name+
                      eikonal.harness.native.agent:+agents-service-name+
                      eikonal.harness.native.goal:+goal-service-name+
                      eikonal.harness.native.session-projection:+session-projections-service-name+))
   (group "planning"
          (list (row "plan-mode" "native-context-plugin"
                     (list :services (vector :plan-mode-controller)
                           :provide (list (cons :plan-mode-controller
                                                eikonal.harness.native.plan-mode:+plan-mode-service-name+))
                           :config (list :section +plan-mode-section+))
                     :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+
                                   eikonal.harness.native.system-prompt:+system-prompt-service-name+
                                   eikonal.harness.native.session-projection:+session-projections-service-name+
                                   eikonal.harness.native.agent:+agents-service-name+)))
          (list (cons +plan-mode-service-name+ t)))
   ;; The preset isolates compaction's services one realm per preset.  The
   ;; standard tree mounts one preset, but it lives under the host tree's root
   ;; realm alongside the agent face's scope, so the realms are what keep a
   ;; second mounted preset (or a host row) from colliding on these names.
   (group "compaction"
          (list (row "compaction-basic" "native-context-plugin"
                     (list :services (vector :basic-compaction-engine)
                           :provide (list (cons :basic-compaction-engine
                                                eikonal.harness.native.compaction:+compaction-service-name+)))
                     :inject eikonal.harness.native.compaction-basic:+compaction-inject+)
                (row "command-compact" "native-context-plugin"
                     (list :services (vector :command-compact-service) :provide nil)
                     :inject (list eikonal.harness.native.commands:+commands-service-name+
                                   eikonal.harness.native.compaction:+compaction-service-name+))
                (row "tool-result-pruner" "native-context-plugin"
                     (list :services (vector :tool-result-pruner)
                           :provide (list (cons :tool-result-pruner
                                                eikonal.harness.native.compaction-tool-result-pruner:+tool-result-pruner-service-name+)))
                     :inject (list eikonal.harness.native.compaction-basic:+token-meter-service-name+)))
          (list (cons +compaction-service-name+ t)
                (cons +tool-result-pruner-service-name+ t)))
   (row "tool-ask-user" "native-context-plugin"
        (list :services (vector :ask-user-tool-service) :provide nil)
        :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+
                      eikonal.harness.native.user-questions:+user-questions-service-name+))
   (native-todo-row)
   (row "tool-web" "native-context-plugin"
        (list :services (vector :tool-web-service) :provide nil
              :config (list :fetch t :search-timeout-ms 60000))
        :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+
                      eikonal.harness.native.web:+web-service-name+
                      eikonal.harness.native.system-prompt:+system-prompt-service-name+))
   (row "present" "native-context-plugin"
        (list :services (vector :present-tool-service) :provide nil)
        :inject (list eikonal.harness.native.tools:+tool-runtime-service-name+
                      eikonal.harness.native.agent:+agents-service-name+
                      eikonal.harness.native.fs:+fs-service-name+))))
