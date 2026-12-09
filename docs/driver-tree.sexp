(:format 1 :row-count 76 :host-omitted
 (("tool-plugin-manager"
   . "disabled: true in the base tree, the web-app bundle, and the agent face; only the web UI's plugin manager enables it")
  ("plugin-manager"
   . "no Cordis plugin in this port (the service library was retired on 2026-11-07), and upstream's row is disabled without profileContext")
  ("hmr" . "no file watcher in this port; a development-time tool")
  ("typert" . "the typed-RPC chain has no client after the webui cut")
  ("typert-loader" . "the typed-RPC chain has no client after the webui cut")
  ("typert-gateway" . "the typed-RPC chain has no client after the webui cut")
  ("session-query-sqlite"
   . "its seam is not ported and the shipped configuration never opens SQLite")
  ("session-telemetry-otel"
   . "its seam is not ported and the OTel SDK has no counterpart here")
  ("plugin-package-inventory-deepseek"
   . "the contribution enumerates an npm package graph this port does not have")
  ("llm-pi-ai"
   . "an adapter for a provider SDK this port does not carry; llm-deepseek is the shipped route")
  ("skill-badge" . "disabled: true in the base tree")
  ("tool-bash"
   . "owned by the agent face (the web-app bundle disables the host row)")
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
  ("tool-ralph"
   . "disabled: true in the base tree, and the Ralph loop belongs to the cut workflow family")
  ("subagent" . "cut: the standard profile does not compose delegation")
  ("subagent-spawn-in-process" . "cut with the delegation family")
  ("subagent-fork-in-process" . "cut with the delegation family")
  ("tool-subagent-control" . "cut with the delegation family")
  ("tool-subagent-list-agents" . "cut with the delegation family")
  ("tool-subagent" . "cut with the delegation family")
  ("tool-subagent-fork" . "cut with the delegation family")
  ("workflow-ptc"
   . "cut by the standard profile; mountable as a row together with tool-workflow and the delegation family")
  ("tool-workflow"
   . "cut with the workflow family; mountable beside workflow-ptc"))
 :agent-omitted
 (("persona"
   . "the deployment persona section is owned by the host `system-prompt' row, which carries the same text; the preset's row shadows it per scope, and this driver mounts one preset at the root")
  ("delegation"
   . "cut: the standard profile does not compose delegation, and the workflow family mounts on its seam")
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
 :rows
 ((:id "timer" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%timer-service)))
  (:id "llm" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%llm-runtime)))
  (:id "deepseek-llm-api-extensions" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%deepseek-llm-api-extensions)))
  (:id "agent" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%agent-registry)) :inject
   (eikonal.harness.native.session-projection::session-projections))
  (:id "session" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%session-store)))
  (:id "session-projection" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%session-projections)))
  (:id "storage" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%storage-hub)))
  (:id "storage-json" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%storage-json-service)
    :provide nil :config (:root "/tmp/eikonal-driver-tree/home/storages"))
   :inject (eikonal.harness.native.storage-protocol:storage))
  (:id "storage-domain" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%storage-domain-service)
    :provide nil :config (:backend "json"))
   :inject
   (eikonal.harness.native.storage-protocol:storage "storage.backend.json"))
  (:id "subprocess" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%local-subprocess-runtime)))
  (:id "sandbox" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%local-sandbox-provider)))
  (:id "sandbox-policy" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%sandbox-policy) :config
    (:mode :workspace-write :workspace-root
     "/tmp/eikonal-driver-tree/workspace"))
   :inject (eikonal.harness.native.session-projection::session-projections))
  (:id "bash-sandbox" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%sandbox-bash-executor)
    :config (:timeout-ms 60000))
   :inject
   (eikonal.harness.native.subprocess::subprocess
    eikonal.harness.native.sandbox::sandbox
    eikonal.harness.native.sandbox-policy:sandbox-policy))
  (:id "approval" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%approval-service)
    :config (:policy :ask))
   :inject
   (eikonal.harness.native.session-projection::session-projections
    eikonal.harness.native.system-prompt:system-prompt))
  (:id "permission" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%permission-preset-service) :config
    (:presets
     ("read-only" (:sandbox :read-only :approval :ask) "workspace-write"
      (:sandbox :workspace-write :approval :ask :name "workspace-write"
       :description
       "Write inside the workspace and permitted temporary directories; wider retries require approval.")
      "danger-full-access"
      (:sandbox :danger-full-access :approval :never :name "danger-full-access"
       :description "Full file access without approval prompts."))))
   :inject
   (eikonal.harness.native.shell::shell
    eikonal.harness.native.user-approval::approval
    eikonal.harness.native.session::sessions
    eikonal.harness.native.session-projection::session-projections))
  (:id "shell-env" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%shell-env-service)))
  (:id "settings" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%settings-service)))
  (:id "credentials" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%credentials-local-service)))
  (:id "session-persistence-jsonl" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%jsonl-session-persistence) :config
    (:root "/tmp/eikonal-driver-tree/home/sessions")))
  (:id "attachment-local" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%local-attachment-store)))
  (:id "session-log-deepseek" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%session-log-deepseek-service)
    :provide nil)
   :inject
   (eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions
    eikonal.harness.native.session::sessions))
  (:id "session-title" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%session-title-service)
    :config (:fallback-max-words 5 :fallback-max-bytes 40 :max-title-bytes 80))
   :inject
   (eikonal.harness.native.session::sessions
    eikonal.harness.native.session-projection::session-projections
    eikonal.harness.native.agent::agents))
  (:id "session-title-llm" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%first-prompt-service)
    :provide nil :config
    (:target-words 5 :target-cjk-characters 10 :max-input-bytes 4096
     :max-output-tokens 64 :timeout-ms 60000))
   :inject
   (eikonal.harness.native.session-title::session-title
    eikonal.harness.native.llm:llm eikonal.harness.native.session::sessions))
  (:id "user-questions" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%user-question-service))
   :inject (eikonal.harness.native.agent::agents))
  (:id "agent-default-model" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%agent-default-model-service)
    :config (:provider "deepseek-official" :model "deepseek-flash"))
   :inject (eikonal.harness.native.settings:settings))
  (:id "jobs" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%local-job-registry))
   :inject (eikonal.harness.native.agent::agents))
  (:id "llm-retry" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%llm-retry-service)
    :provide nil)
   :inject
   (eikonal.harness.native.agent::agents
    eikonal.harness.native.session-projection::session-projections))
  (:id "session-projection-cache" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%session-projection-cache-service)
    :config (:write-every-events 200 :write-interval-ms 5000))
   :inject
   (eikonal.harness.native.storage-protocol:storage-domain
    eikonal.harness.native.session-projection::session-projections
    eikonal.harness.native.session::sessions))
  (:id "fs-observation-policy" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%fs-observation) :provide
    nil))
  (:id "fs-sandbox" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%sandboxed-file-system))
   :inject (eikonal.harness.native.sandbox-policy:sandbox-policy))
  (:id "working-directory" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%working-directory-service))
   :inject
   ("fs" eikonal.harness.native.session-projection::session-projections
    eikonal.harness.native.system-prompt:system-prompt))
  (:id "tool-working-directory" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%working-directory-tool)
    :provide nil)
   :inject
   (eikonal.harness.native.tools::tools
    eikonal.harness.native.working-directory::working-directory))
  (:id "skill" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%skill-registry)))
  (:id "commands" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%command-runtime-service)))
  (:id "command-feedback" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%session-feedback-service
      eikonal.harness.boot.standard-driver::%command-feedback-service)
    :provide
    ((:session-feedback-service
      . eikonal.harness.native.command-feedback::session-feedback)))
   :inject
   (eikonal.harness.native.commands::commands
    eikonal.harness.native.session::sessions))
  (:id "goal" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%goal-service)) :inject
   (eikonal.harness.native.agent::agents
    eikonal.harness.native.session-projection::session-projections))
  (:id "goal-round-driver" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%goal-round-driver-service)
    :provide nil)
   :inject
   (eikonal.harness.native.agent::agents eikonal.harness.native.goal::goals
    eikonal.harness.native.session::sessions))
  (:id "token-meter" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%token-meter-service))
   :inject (eikonal.harness.native.session-projection::session-projections))
  (:id "image-offload" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%compaction-image-offload-service)
    :provide nil)
   :inject
   (eikonal.harness.native.agent::agents
    eikonal.harness.native.session::sessions))
  (:id "session-checkpoint-policy" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%checkpoint-policy)
    :provide nil)
   :inject
   (eikonal.harness.native.llm:llm
    eikonal.harness.native.session-persistence:session-persistence
    eikonal.harness.native.session::sessions
    eikonal.harness.native.tools::tools))
  (:id "spill-local" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%local-spill-store)))
  (:id "spill-policy" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%spill-policy-service)
    :provide nil :config (:max-inline-tokens 200))
   :inject (eikonal.harness.native.tools::tools))
  (:id "timeout-policy" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%timeout-policy) :provide
    nil)
   :inject (eikonal.harness.native.tools::tools))
  (:id "repeat-tool-reminder" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%repeat-tool-reminder)
    :provide nil))
  (:id "ptc-runtime" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%ptc-runtime)))
  (:id "web" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%web-runtime) :config
    (:search-provider "deepseek-official" :fetch-provider "http")))
  (:id "web-search-deepseek" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%web-search-deepseek-service)
    :provide nil :config (:api-key-env "DEEPSEEK_API_KEY"))
   :inject
   (eikonal.harness.native.web::web eikonal.harness.native.agent::agents))
  (:id "web-fetch-http" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%web-fetch-http-service)
    :provide nil)
   :inject (eikonal.harness.native.web::web))
  (:id "mcp-resources" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%mcp-resource-runtime-service)
    :provide nil)
   :inject (eikonal.harness.native.tools::tools))
  (:id "agent-presets" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%agent-presets-service)
    :config (:default "standard"))
   :inject (eikonal.harness.native.session-projection::session-projections))
  (:id "tools" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%tool-runtime-service))
   :inject
   (eikonal.harness.native.system-prompt:system-prompt
    eikonal.harness.native.ptc-runtime:ptc-runtime
    eikonal.harness.native.user-approval::approval
    eikonal.harness.native.sandbox-policy:sandbox-policy
    eikonal.harness.native.working-directory::working-directory))
  (:id "tool-executor-native" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%native-executor)
    :provide nil)
   :inject (eikonal.harness.native.tools::tools))
  (:id "system-prompt" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%system-prompt) :config
    (:persona-prefix
     "You are a coding agent powered by the {{model}} model.")))
  (:id "llm-deepseek" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%llm-deepseek-service)
    :provide nil :config
    (:api-key-env "DEEPSEEK_API_KEY" :fetch
     eikonal.harness.util.http:http-request))
   :inject (eikonal.harness.native.llm:llm))
  (:id "agent-loop" :name "native-context-plugin" :config
   (:services #(eikonal.harness.boot.standard-driver::%agent-loop-service)
    :config (:agents #()))
   :inject
   (eikonal.harness.native.agent::agents
    eikonal.harness.native.session::sessions
    eikonal.harness.native.tools::tools
    eikonal.harness.native.system-prompt:system-prompt
    eikonal.harness.native.session-projection::session-projections))
  (:id "preset-standard" :name "native-context-plugin" :config
   (:services
    #(eikonal.harness.boot.standard-driver::%agent-preset-integration-service)
    :provide nil :config
    (:id "standard" :order 1 :plugins
     #((:id "persona" :name "native-context-plugin" :config
        (:services #(eikonal.harness.boot.standard-driver::%persona-service)
         :provide nil :config
         (:prefix "You are a coding agent powered by the {{model}} model."))
        :inject (eikonal.harness.native.system-prompt:system-prompt))
       (:id "agent-instructions" :name "native-context-plugin" :config
        (:services
         #(eikonal.harness.boot.standard-driver::%agent-instructions-service)
         :provide nil :config (:max-bytes 65536))
        :inject (eikonal.harness.native.agent::agents))
       (:id "tool-bash" :name "native-context-plugin" :config
        (:services #(eikonal.harness.boot.standard-driver::%tool-bash-service)
         :provide nil)
        :inject
        (eikonal.harness.native.tools::tools
         eikonal.harness.native.shell::shell
         eikonal.harness.native.system-prompt:system-prompt
         eikonal.harness.native.shell-env::shell-env))
       (:id "tool-fs" :name "native-context-plugin" :config
        (:services #(eikonal.harness.boot.standard-driver::%tool-fs-service)
         :provide nil)
        :inject
        (eikonal.harness.native.tools::tools "fs"
         eikonal.harness.native.system-prompt:system-prompt
         eikonal.harness.native.working-directory::working-directory))
       (:id "tool-fs-search" :name "native-context-plugin" :config
        (:services
         #(eikonal.harness.boot.standard-driver::%tool-fs-search-service)
         :provide nil :config (:sample-over-cap-glob-results nil))
        :inject
        (eikonal.harness.native.tools::tools
         eikonal.harness.native.system-prompt:system-prompt
         eikonal.harness.native.subprocess::subprocess))
       (:id "tool-jobs" :name "native-context-plugin" :config
        (:services #(eikonal.harness.boot.standard-driver::%tool-jobs-service)
         :provide nil)
        :inject
        (eikonal.harness.native.tools::tools eikonal.harness.native.jobs::jobs
         eikonal.harness.native.system-prompt:system-prompt))
       (:id "skill-filesystem" :name "native-context-plugin" :config
        (:services
         #(eikonal.harness.boot.standard-driver::%skill-filesystem-service)
         :provide nil)
        :inject (eikonal.harness.native.skill::skills))
       (:id "tool-skill" :name "native-context-plugin" :config
        (:services #(eikonal.harness.boot.standard-driver::%tool-skill-service)
         :provide nil)
        :inject
        (eikonal.harness.native.agent::agents
         eikonal.harness.native.tools::tools
         eikonal.harness.native.skill::skills))
       (:id "command-goal" :name "native-context-plugin" :config
        (:services
         #(eikonal.harness.boot.standard-driver::%command-goal-service)
         :provide nil)
        :inject
        (eikonal.harness.native.commands::commands
         eikonal.harness.native.goal::goals))
       (:id "tool-goal" :name "native-context-plugin" :config
        (:services #(eikonal.harness.boot.standard-driver::%goal-tool-service)
         :provide nil)
        :inject
        (eikonal.harness.native.tools::tools
         eikonal.harness.native.system-prompt:system-prompt
         eikonal.harness.native.agent::agents
         eikonal.harness.native.goal::goals
         eikonal.harness.native.session-projection::session-projections))
       (:id "planning" :name "group" :group t :isolate
        ((eikonal.harness.native.plan-mode::plan-mode . t)) :config
        ((:id "plan-mode" :name "native-context-plugin" :config
          (:services
           #(eikonal.harness.boot.standard-driver::%plan-mode-controller)
           :config
           (:section
            "You are in plan mode. Stay in plan mode until exit_plan_mode succeeds or the user switches the session mode. Imperative language to implement changes means plan the implementation, not execute it. A user's conversational agreement — including an answer confirming something you asked — approves nothing and does not end plan mode; fold the confirmed decision into the plan and submit it through exit_plan_mode.

Explore first. Use non-mutating reads, searches, static analysis, and checks to ground the plan in the actual repository. Do not edit or write files, change configuration, run formatters or code generation that rewrites tracked files, commit, or otherwise carry out the plan. Prefer existing functions and patterns over new machinery.

The tool catalog stays the same across modes for request-cache stability. These plan-mode rules override any later tool description or guidance that suggests using mutation tools; those tools remain listed to keep the tool catalog unchanged. Do not use todo_write to track this planning phase: it tracks implementation after an approved plan, while the plan itself belongs in exit_plan_mode.

Resolve discoverable facts by inspection. Use ask_user_question only for user-owned choices or material ambiguity that inspection cannot answer. Do not ask the user where code lives or how current behavior works when you can find out.

Make the plan decision-complete: state the goal and success criteria; group implementation changes by subsystem; identify public API, schema, and data-flow changes; cover edge cases, failure modes, tests, acceptance criteria, and explicit assumptions. Keep it concise enough to review but detailed enough that another engineer can implement it without making design decisions.

When ready, call exit_plan_mode with the complete plan markdown, starting with a # title. Make exit_plan_mode the only and final tool call in that assistant response: it presents the plan for approval, and implementation begins only in a later step after approval. Do not paste the final plan as a plain reply or ask \"should I proceed?\" through prose or ask_user_question. If review rejects it, incorporate the feedback and present again. If the review channel is unavailable or aborted, stay in plan mode and ask the user to switch modes manually; do not proceed with implementation."))
          :inject
          (eikonal.harness.native.tools::tools
           eikonal.harness.native.system-prompt:system-prompt
           eikonal.harness.native.session-projection::session-projections
           eikonal.harness.native.agent::agents)
          :publishes (eikonal.harness.native.plan-mode::plan-mode))))
       (:id "compaction" :name "group" :group t :isolate
        ((eikonal.harness.native.compaction::compaction . t)
         (eikonal.harness.native.compaction-tool-result-pruner:tool-result-pruner
          . t))
        :config
        ((:id "compaction-basic" :name "native-context-plugin" :config
          (:services
           #(eikonal.harness.boot.standard-driver::%basic-compaction-engine)
           :config nil)
          :inject
          (eikonal.harness.native.llm:llm
           eikonal.harness.native.compaction-basic:token-meter
           eikonal.harness.native.session::sessions)
          :publishes (eikonal.harness.native.compaction::compaction))
         (:id "command-compact" :name "native-context-plugin" :config
          (:services
           #(eikonal.harness.boot.standard-driver::%command-compact-service)
           :provide nil)
          :inject
          (eikonal.harness.native.commands::commands
           eikonal.harness.native.compaction::compaction))
         (:id "tool-result-pruner" :name "native-context-plugin" :config
          (:services
           #(eikonal.harness.boot.standard-driver::%tool-result-pruner) :config
           nil)
          :inject (eikonal.harness.native.compaction-basic:token-meter)
          :publishes
          (eikonal.harness.native.compaction-tool-result-pruner:tool-result-pruner))))
       (:id "tool-ask-user" :name "native-context-plugin" :config
        (:services
         #(eikonal.harness.boot.standard-driver::%ask-user-tool-service)
         :provide nil)
        :inject
        (eikonal.harness.native.tools::tools
         eikonal.harness.native.user-questions::user-questions))
       (:id "tool-todo" :name "native-context-plugin" :config
        (:services #(eikonal.harness.boot.standard-driver::%todo-tool) :provide
         nil :config (:max-items 100 :allow-parallel-in-progress t))
        :inject
        (eikonal.harness.native.tools::tools
         eikonal.harness.native.session-projection::session-projections))
       (:id "tool-web" :name "native-context-plugin" :config
        (:services #(eikonal.harness.boot.standard-driver::%tool-web-service)
         :provide nil :config (:fetch t :search-timeout-ms 60000))
        :inject
        (eikonal.harness.native.tools::tools eikonal.harness.native.web::web
         eikonal.harness.native.system-prompt:system-prompt))
       (:id "present" :name "native-context-plugin" :config
        (:services
         #(eikonal.harness.boot.standard-driver::%present-tool-service)
         :provide nil)
        :inject
        (eikonal.harness.native.tools::tools
         eikonal.harness.native.agent::agents "fs")))))
   :inject
   (eikonal.harness.native.agent::agents eikonal.harness.native.tools::tools
    eikonal.harness.native.shell::shell
    eikonal.harness.native.system-prompt:system-prompt
    eikonal.harness.native.shell-env::shell-env "fs"
    eikonal.harness.native.working-directory::working-directory
    eikonal.harness.native.subprocess::subprocess
    eikonal.harness.native.jobs::jobs eikonal.harness.native.skill::skills
    eikonal.harness.native.commands::commands
    eikonal.harness.native.goal::goals
    eikonal.harness.native.session-projection::session-projections
    eikonal.harness.native.llm:llm
    eikonal.harness.native.compaction-basic:token-meter
    eikonal.harness.native.session::sessions
    eikonal.harness.native.user-questions::user-questions
    eikonal.harness.native.web::web
    eikonal.harness.native.agent-preset-registry::agent-presets))))
