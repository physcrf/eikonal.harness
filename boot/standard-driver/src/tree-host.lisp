;;;; tree-host.lisp --- the host face rows (RH2.6 split from tree.lisp).

(in-package #:eikonal.harness.boot.standard-driver)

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

