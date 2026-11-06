(:generated "2026-11-07"
 :counts (:systems 212 :plugins 53 :services 57 :libraries 100 :umbrellas 2 :test_systems 209)
 :systems (
  (:name "cordis" :kind :library :path "cordis/cordis.asd"
   :depends-on ("alexandria" "serapeum" "cl-ppcre" "trivia" "closer-mop" "cosmokit" "eikonal.harness.util.threads")
   )
  (:name "cordis-include" :kind :library :path "cordis-include/cordis-include.asd"
   :depends-on ("cordis" "cordis-loader" "cosmokit" "uiop")
   )
  (:name "cordis-loader" :kind :service :path "cordis-loader/cordis-loader.asd"
   :depends-on ("cordis" "cosmokit" "uiop")
   :services ("loader")
   )
  (:name "cordis-logger-console" :kind :plugin :path "cordis-logger-console/cordis-logger-console.asd"
   :depends-on ("cordis" "cosmokit")
   :plugins ("logger-console")
   )
  (:name "cordis-timer" :kind :service :path "cordis-timer/cordis-timer.asd"
   :depends-on ("cordis")
   :services ("timer")
   )
  (:name "cosmokit" :kind :library :path "cosmokit/cosmokit.asd"
   :depends-on ("cosmokit" "fiveam")
   )
  (:name "eikonal.harness" :kind :umbrella :path "eikonal.harness.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.acp.acp" :kind :library :path "acp/acp/eikonal.harness.acp.acp.asd"
   :depends-on ("uiop" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.api.account-controller" :kind :library :path "api/account-controller/eikonal.harness.api.account-controller.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.api.job-controller" :kind :library :path "api/job-controller/eikonal.harness.api.job-controller.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.api.remote-access" :kind :library :path "api/remote-access/eikonal.harness.api.remote-access.asd"
   :depends-on ("uiop" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.apps.cli" :kind :library :path "apps/cli/eikonal.harness.apps.cli.asd"
   :depends-on ("uiop" "eikonal.harness.boot.app-boot" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.attachment.attachment" :kind :service :path "attachment/attachment/eikonal.harness.attachment.attachment.asd"
   :depends-on ("cordis" "cosmokit" "eikonal.harness.util.timeout")
   :services ("attachment-store")
   )
  (:name "eikonal.harness.attachment.attachment-local" :kind :service :path "attachment/attachment-local/eikonal.harness.attachment.attachment-local.asd"
   :depends-on ("eikonal.harness.attachment.attachment" "eikonal.harness.util.atomic-write" "eikonal.harness.util.crypto" "eikonal.harness.util.home-paths" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "schemastery" "cordis")
   :services ("local-attachment-store")
   )
  (:name "eikonal.harness.boot.app-boot" :kind :library :path "boot/app-boot/eikonal.harness.boot.app-boot.asd"
   :depends-on ("cordis" "cordis-loader" "cordis-include" "cosmokit" "schemastery" "eikonal.harness.util.home-paths" "eikonal.harness.util.launch-environment" "eikonal.harness.util.json" "eikonal.harness.util.official-bundles")
   )
  (:name "eikonal.harness.boot.cmdline" :kind :library :path "boot/cmdline/eikonal.harness.boot.cmdline.asd"
   :depends-on ("cordis")
   )
  (:name "eikonal.harness.boot.config-editor" :kind :library :path "boot/config-editor/eikonal.harness.boot.config-editor.asd"
   :depends-on ("eikonal.harness.boot.app-boot" "eikonal.harness.util.atomic-write" "eikonal.harness.boot.hmr" "cordis")
   )
  (:name "eikonal.harness.boot.hmr" :kind :library :path "boot/hmr/eikonal.harness.boot.hmr.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.boot.minimal" :kind :library :path "boot/minimal/eikonal.harness.boot.minimal.asd"
   :depends-on ("cordis" "cordis-timer" "eikonal.harness.boot.app-boot" "eikonal.harness.core.agent" "eikonal.harness.core.agent-loop" "eikonal.harness.core.session" "eikonal.harness.core.system-prompt" "eikonal.harness.core.tools" "eikonal.harness.core.tool-executor-native" "eikonal.harness.preset.agent-preset-registry" "eikonal.harness.llm.deepseek-llm-api-extensions" "eikonal.harness.llm.llm" "eikonal.harness.llm.llm-retry" "eikonal.harness.llm.llm-deepseek" "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.session.session-projection" "eikonal.harness.shell.tool-bash-persistent" "eikonal.harness.subprocess.subprocess-local" "eikonal.harness.terminal.terminal" "eikonal.harness.terminal.terminal-bash" "eikonal.harness.util.crypto" "eikonal.harness.util.http" "eikonal.harness.util.json" "uiop")
   )
  (:name "eikonal.harness.boot.minimal-driver" :kind :library :path "boot/minimal-driver/eikonal.harness.boot.minimal-driver.asd"
   :depends-on ("eikonal.harness.boot.minimal" "eikonal.harness.boot.turn" "eikonal.harness.util.threads" "eikonal.harness.util.json" "sb-bsd-sockets" "sb-posix" "uiop")
   )
  (:name "eikonal.harness.boot.plugin-compatibility" :kind :library :path "boot/plugin-compatibility/eikonal.harness.boot.plugin-compatibility.asd"
   :depends-on ("eikonal.harness.util.json" "cl-ppcre")
   )
  (:name "eikonal.harness.boot.plugin-manager" :kind :library :path "boot/plugin-manager/eikonal.harness.boot.plugin-manager.asd"
   :depends-on ("eikonal.harness.boot.app-boot" "eikonal.harness.util.official-bundles" "eikonal.harness.util.atomic-write" "eikonal.harness.util.home-paths" "cl-ppcre")
   )
  (:name "eikonal.harness.boot.standard-driver" :kind :library :path "boot/standard-driver/eikonal.harness.boot.standard-driver.asd"
   :depends-on ("cordis" "cordis-loader" "cordis-timer" "eikonal.harness.boot.app-boot" "eikonal.harness.util.crypto" "eikonal.harness.util.home-paths" "eikonal.harness.llm.llm" "eikonal.harness.llm.llm-retry" "eikonal.harness.llm.deepseek-llm-api-extensions" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.core.tool-executor-native" "eikonal.harness.session.session-projection" "eikonal.harness.storage.storage" "eikonal.harness.storage.storage-json" "eikonal.harness.storage.storage-domain" "eikonal.harness.subprocess.subprocess-local" "eikonal.harness.sandbox.sandbox" "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.sandbox.sandbox-local" "eikonal.harness.shell.bash-sandbox" "eikonal.harness.interaction.user-approval" "eikonal.harness.interaction.permission-presets" "eikonal.harness.shell.shell-env" "eikonal.harness.settings.settings" "eikonal.harness.credentials.credentials-local" "eikonal.harness.session.session-persistence-jsonl" "eikonal.harness.attachment.attachment-local" "eikonal.harness.session.session-log-deepseek" "eikonal.harness.session.session-title" "eikonal.harness.session.session-title-first-prompt-llm" "eikonal.harness.interaction.user-questions" "eikonal.harness.core.agent-default-model" "eikonal.harness.jobs.jobs-local" "eikonal.harness.session.session-projection-cache" "eikonal.harness.fs.fs-observation-policy" "eikonal.harness.fs.fs-sandbox" "eikonal.harness.session.working-directory" "eikonal.harness.session.tool-working-directory" "eikonal.harness.skill.skill" "eikonal.harness.interaction.commands" "eikonal.harness.feedback.command-feedback" "eikonal.harness.goal.goal" "eikonal.harness.goal.goal-round-driver" "eikonal.harness.llm.token-meter" "eikonal.harness.compaction.compaction-image-offload" "eikonal.harness.session.session-checkpoint-policy" "eikonal.harness.spill.spill-local" "eikonal.harness.guard.timeout-policy" "eikonal.harness.guard.repeat-tool-reminder" "eikonal.harness.ptc-runtime.ptc-runtime" "eikonal.harness.web.web" "eikonal.harness.web.web-search-deepseek" "eikonal.harness.web.web-fetch-http" "eikonal.harness.mcp.mcp-resources" "eikonal.harness.core.tools" "eikonal.harness.core.system-prompt" "eikonal.harness.llm.llm-deepseek" "eikonal.harness.util.http" "eikonal.harness.core.agent-loop" "eikonal.harness.preset.agent-preset-registry" "eikonal.harness.preset.agent-preset" "eikonal.harness.preset.persona" "eikonal.harness.context.agent-instructions" "eikonal.harness.shell.tool-bash" "eikonal.harness.fs.tool-fs" "eikonal.harness.fs.tool-fs-search" "eikonal.harness.jobs.tool-jobs" "eikonal.harness.skill.skill-filesystem" "eikonal.harness.skill.tool-skill" "eikonal.harness.goal.command-goal" "eikonal.harness.goal.tool-goal" "eikonal.harness.plan.plan-mode" "eikonal.harness.compaction.compaction-basic" "eikonal.harness.compaction.command-compact" "eikonal.harness.compaction.compaction-tool-result-pruner" "eikonal.harness.interaction.tool-ask-user" "eikonal.harness.todo.tool-todo" "eikonal.harness.web.tool-web" "eikonal.harness.deliverables.tool-present")
   )
  (:name "eikonal.harness.boot.turn" :kind :library :path "boot/turn/eikonal.harness.boot.turn.asd"
   :depends-on ("cordis" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.agent-loop" "eikonal.harness.preset.agent-preset-registry" "eikonal.harness.util.closed-set" "eikonal.harness.util.crypto")
   )
  (:name "eikonal.harness.compaction.command-compact" :kind :plugin :path "compaction/command-compact/eikonal.harness.compaction.command-compact.asd"
   :depends-on ("cordis" "eikonal.harness.interaction.commands" "eikonal.harness.compaction.compaction" "eikonal.harness.util.timeout" "eikonal.harness.util.values")
   :plugins ("command-compact")
   )
  (:name "eikonal.harness.compaction.compaction" :kind :service :path "compaction/compaction/eikonal.harness.compaction.compaction.asd"
   :depends-on ("cordis" "eikonal.harness.core.session")
   :services ("compaction-engine")
   )
  (:name "eikonal.harness.compaction.compaction-basic" :kind :service :path "compaction/compaction-basic/eikonal.harness.compaction.compaction-basic.asd"
   :depends-on ("cordis" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.llm.llm" "eikonal.harness.compaction.compaction" "eikonal.harness.compaction.compaction-tool-result-pruner" "eikonal.harness.util.values" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto")
   :services ("basic-compaction-engine" "token-meter")
   )
  (:name "eikonal.harness.compaction.compaction-image-offload" :kind :plugin :path "compaction/compaction-image-offload/eikonal.harness.compaction.compaction-image-offload.asd"
   :depends-on ("cordis" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.session.session-projection" "eikonal.harness.llm.llm" "eikonal.harness.util.values" "eikonal.harness.util.timeout")
   :plugins ("compaction-image-offload")
   )
  (:name "eikonal.harness.compaction.compaction-tool-result-pruner" :kind :service :path "compaction/compaction-tool-result-pruner/eikonal.harness.compaction.compaction-tool-result-pruner.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.session" "eikonal.harness.llm.llm")
   :services ("tool-result-pruner")
   )
  (:name "eikonal.harness.computer-use.computer-use" :kind :library :path "computer-use/computer-use/eikonal.harness.computer-use.computer-use.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.context.agent-instructions" :kind :plugin :path "context/agent-instructions/eikonal.harness.context.agent-instructions.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.json" "eikonal.harness.util.values" "eikonal.harness.util.home-paths" "eikonal.harness.util.timeout" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "eikonal.harness.session.session-projection" "eikonal.harness.fs.fs")
   :plugins ("agent-instructions")
   )
  (:name "eikonal.harness.context.harness-dev-context" :kind :library :path "context/harness-dev-context/eikonal.harness.context.harness-dev-context.asd"
   :depends-on ("eikonal.harness.util.json")
   )
  (:name "eikonal.harness.context.time-context" :kind :library :path "context/time-context/eikonal.harness.context.time-context.asd"
   :depends-on ("uiop" "eikonal.harness.util.json" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.session.session-projection" "eikonal.harness.util.timeout")
   )
  (:name "eikonal.harness.core.agent" :kind :service :path "core/agent/eikonal.harness.core.agent.asd"
   :depends-on ("cordis" "eikonal.harness.util.timeout" "eikonal.harness.llm.llm" "eikonal.harness.core.scope" "eikonal.harness.core.session" "eikonal.harness.session.session-projection")
   :services ("agent-registry")
   )
  (:name "eikonal.harness.core.agent-default-model" :kind :service :path "core/agent-default-model/eikonal.harness.core.agent-default-model.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.agent" "eikonal.harness.settings.settings" "eikonal.harness.util.json")
   :services ("agent-default-model-config")
   )
  (:name "eikonal.harness.core.agent-loop" :kind :service :path "core/agent-loop/eikonal.harness.core.agent-loop.asd"
   :depends-on ("cordis" "cosmokit" "schemastery" "lparallel" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.scope" "eikonal.harness.core.system-prompt" "eikonal.harness.core.tools" "eikonal.harness.settings.settings" "eikonal.harness.session.session-persistence" "eikonal.harness.session.session-persistence-jsonl" "eikonal.harness.session.session-projection" "eikonal.harness.util.threads")
   :services ("agent-loop-service")
   )
  (:name "eikonal.harness.core.agent-tool-presentation" :kind :plugin :path "core/agent-tool-presentation/eikonal.harness.core.agent-tool-presentation.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.tools" "eikonal.harness.ptc-runtime.ptc-runtime")
   :plugins ("tool-presentation")
   )
  (:name "eikonal.harness.core.scope" :kind :library :path "core/scope/eikonal.harness.core.scope.asd"
   :depends-on ("cordis")
   )
  (:name "eikonal.harness.core.session" :kind :service :path "core/session/eikonal.harness.core.session.asd"
   :depends-on ("cordis" "cosmokit" "eikonal.harness.util.threads" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.util.home-paths" "eikonal.harness.llm.llm" "eikonal.harness.core.scope")
   :services ("session-store")
   )
  (:name "eikonal.harness.core.system-prompt" :kind :service :path "core/system-prompt/eikonal.harness.core.system-prompt.asd"
   :depends-on ("cordis" "cl-ppcre" "schemastery" "eikonal.harness.util.values" "eikonal.harness.core.scope")
   :services ("system-prompt")
   )
  (:name "eikonal.harness.core.tool-executor-native" :kind :plugin :path "core/tool-executor-native/eikonal.harness.core.tool-executor-native.asd"
   :depends-on ("cordis" "eikonal.harness.core.tools")
   :plugins ("native-tool-executor")
   )
  (:name "eikonal.harness.core.tool-executor-ptc" :kind :plugin :path "core/tool-executor-ptc/eikonal.harness.core.tool-executor-ptc.asd"
   :depends-on ("cordis" "eikonal.harness.core.tools" "eikonal.harness.ptc-runtime.ptc-runtime")
   :plugins ("ptc-tool-executor")
   )
  (:name "eikonal.harness.core.tools" :kind :service :path "core/tools/eikonal.harness.core.tools.asd"
   :depends-on ("cordis" "schemastery" "lparallel" "eikonal.harness.util.threads" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.llm.llm" "eikonal.harness.core.scope" "eikonal.harness.core.system-prompt" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.fs.fs-local" "eikonal.harness.session.working-directory" "eikonal.harness.sandbox.sandbox" "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.ptc-runtime.ptc-runtime" "eikonal.harness.interaction.user-approval")
   :services ("tool-runtime")
   )
  (:name "eikonal.harness.credentials.credentials" :kind :service :path "credentials/credentials/eikonal.harness.credentials.credentials.asd"
   :depends-on ("cordis" "cl-ppcre")
   :services ("credentials")
   )
  (:name "eikonal.harness.credentials.credentials-local" :kind :service :path "credentials/credentials-local/eikonal.harness.credentials.credentials-local.asd"
   :depends-on ("eikonal.harness.credentials.credentials" "eikonal.harness.util.json" "eikonal.harness.util.values" "eikonal.harness.util.atomic-write" "eikonal.harness.util.home-paths" "eikonal.harness.util.launch-environment" "schemastery" "cordis")
   :services ("credentials-local-provider")
   )
  (:name "eikonal.harness.credentials.deepseek-account" :kind :library :path "credentials/deepseek-account/eikonal.harness.credentials.deepseek-account.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.credentials.deepseek-account-platform" :kind :library :path "credentials/deepseek-account-platform/eikonal.harness.credentials.deepseek-account-platform.asd"
   :depends-on ("cl-ppcre" "uiop" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.deliverables.tool-present" :kind :plugin :path "deliverables/tool-present/eikonal.harness.deliverables.tool-present.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.llm.llm" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.fs.fs" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "eikonal.harness.session.session-projection")
   :plugins ("tool-present")
   )
  (:name "eikonal.harness.deliverables.workspace-changes" :kind :library :path "deliverables/workspace-changes/eikonal.harness.deliverables.workspace-changes.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.experimental.agent-team" :kind :library :path "experimental/agent-team/eikonal.harness.experimental.agent-team.asd"
   :depends-on ("cl-ppcre" "uiop")
   )
  (:name "eikonal.harness.experimental.api-speech-to-text" :kind :library :path "experimental/api-speech-to-text/eikonal.harness.experimental.api-speech-to-text.asd"
   :depends-on ("eikonal.harness.util.crypto" "eikonal.harness.experimental.speech-to-text")
   )
  (:name "eikonal.harness.experimental.auto-review" :kind :plugin :path "experimental/auto-review/eikonal.harness.experimental.auto-review.asd"
   :depends-on ("cordis" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "cl-ppcre" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "eikonal.harness.llm.llm" "eikonal.harness.interaction.user-approval" "eikonal.harness.interaction.permission-presets" "eikonal.harness.session.working-directory")
   :plugins ("experimental-auto-review")
   )
  (:name "eikonal.harness.experimental.browser-use-runtime" :kind :library :path "experimental/browser-use-runtime/eikonal.harness.experimental.browser-use-runtime.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.experimental.claude-code-mods" :kind :service :path "experimental/claude-code-mods/eikonal.harness.experimental.claude-code-mods.asd"
   :depends-on ("eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.util.http" "eikonal.harness.core.tools" "eikonal.harness.core.scope" "eikonal.harness.llm.llm" "eikonal.harness.interaction.commands" "eikonal.harness.subprocess.subprocess" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.fs.fs" "eikonal.harness.storage.storage-domain" "schemastery" "cl-ppcre" "cordis")
   :services ("claude-code-mods-service")
   )
  (:name "eikonal.harness.experimental.client-ui-cot-translation" :kind :library :path "experimental/client-ui-cot-translation/eikonal.harness.experimental.client-ui-cot-translation.asd"
   :depends-on ("cl-ppcre" "uiop")
   )
  (:name "eikonal.harness.experimental.hook-protocol" :kind :library :path "experimental/hook-protocol/eikonal.harness.experimental.hook-protocol.asd"
   :depends-on ("eikonal.harness.util.json" "eikonal.harness.core.session" "eikonal.harness.shell.shell" "cl-ppcre" "uiop")
   )
  (:name "eikonal.harness.experimental.hooks-claude-code" :kind :library :path "experimental/hooks-claude-code/eikonal.harness.experimental.hooks-claude-code.asd"
   :depends-on ("eikonal.harness.util.json" "eikonal.harness.experimental.hook-protocol" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.shell.shell" "cl-ppcre")
   )
  (:name "eikonal.harness.experimental.hooks-codex" :kind :library :path "experimental/hooks-codex/eikonal.harness.experimental.hooks-codex.asd"
   :depends-on ("eikonal.harness.util.json" "eikonal.harness.experimental.hook-protocol" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.shell.shell")
   )
  (:name "eikonal.harness.experimental.ptc-runtime-python" :kind :library :path "experimental/ptc-runtime-python/eikonal.harness.experimental.ptc-runtime-python.asd"
   :depends-on ("uiop" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.experimental.speech-to-text" :kind :library :path "experimental/speech-to-text/eikonal.harness.experimental.speech-to-text.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.experimental.speech-to-text-sensevoice" :kind :library :path "experimental/speech-to-text-sensevoice/eikonal.harness.experimental.speech-to-text-sensevoice.asd"
   :depends-on ("eikonal.harness.experimental.speech-to-text" "eikonal.harness.util.json" "cl-ppcre")
   )
  (:name "eikonal.harness.experimental.tool-ralph" :kind :library :path "experimental/tool-ralph/eikonal.harness.experimental.tool-ralph.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.experimental.tool-session-query" :kind :library :path "experimental/tool-session-query/eikonal.harness.experimental.tool-session-query.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.experimental.tool-terminal" :kind :plugin :path "experimental/tool-terminal/eikonal.harness.experimental.tool-terminal.asd"
   :depends-on ("eikonal.harness.util.output-retention" "eikonal.harness.util.crypto" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.terminal.terminal" "eikonal.harness.session.working-directory" "eikonal.harness.core.system-prompt" "eikonal.harness.core.tools")
   :plugins ("tool-terminal")
   )
  (:name "eikonal.harness.experimental.tool-worktree" :kind :plugin :path "experimental/tool-worktree/eikonal.harness.experimental.tool-worktree.asd"
   :depends-on ("eikonal.harness.core.tools" "eikonal.harness.util.json")
   :plugins ("tool-worktree")
   )
  (:name "eikonal.harness.experimental.translator" :kind :library :path "experimental/translator/eikonal.harness.experimental.translator.asd"
   :depends-on ("eikonal.harness.util.json" "eikonal.harness.util.crypto")
   )
  (:name "eikonal.harness.experimental.webhook" :kind :library :path "experimental/webhook/eikonal.harness.experimental.webhook.asd"
   :depends-on ("eikonal.harness.util.json" "eikonal.harness.util.values")
   )
  (:name "eikonal.harness.experimental.webhook-github" :kind :library :path "experimental/webhook-github/eikonal.harness.experimental.webhook-github.asd"
   :depends-on ("eikonal.harness.util.json" "eikonal.harness.util.values" "eikonal.harness.util.crypto" "cl-ppcre")
   )
  (:name "eikonal.harness.experimental.worktree" :kind :service :path "experimental/worktree/eikonal.harness.experimental.worktree.asd"
   :depends-on ("eikonal.harness.util.crypto" "eikonal.harness.util.json" "uiop")
   :services ("local-worktree-service")
   )
  (:name "eikonal.harness.extensions.tool-cordis" :kind :library :path "extensions/tool-cordis/eikonal.harness.extensions.tool-cordis.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.feedback.command-feedback" :kind :plugin :path "feedback/command-feedback/eikonal.harness.feedback.command-feedback.asd"
   :depends-on ("cordis" "eikonal.harness.interaction.commands" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.identity.anonymous-user-id" "eikonal.harness.util.json")
   :plugins ("command-feedback")
   :services ("session-feedback-service")
   )
  (:name "eikonal.harness.fs.fs" :kind :service :path "fs/fs/eikonal.harness.fs.fs.asd"
   :depends-on ("cordis" "eikonal.harness.llm.llm")
   :services ("file-system")
   )
  (:name "eikonal.harness.fs.fs-local" :kind :service :path "fs/fs-local/eikonal.harness.fs.fs-local.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.fs.fs" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.util.home-paths" "eikonal.harness.util.atomic-write")
   :services ("local-file-system")
   )
  (:name "eikonal.harness.fs.fs-observation-policy" :kind :plugin :path "fs/fs-observation-policy/eikonal.harness.fs.fs-observation-policy.asd"
   :depends-on ("cordis" "eikonal.harness.fs.fs")
   :plugins ("fs-observation-policy")
   )
  (:name "eikonal.harness.fs.fs-patch" :kind :library :path "fs/fs-patch/eikonal.harness.fs.fs-patch.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.fs.fs-sandbox" :kind :service :path "fs/fs-sandbox/eikonal.harness.fs.fs-sandbox.asd"
   :depends-on ("cordis" "eikonal.harness.fs.fs" "eikonal.harness.fs.fs-local" "eikonal.harness.sandbox.sandbox" "eikonal.harness.sandbox.sandbox-policy")
   :services ("sandboxed-file-system")
   )
  (:name "eikonal.harness.fs.tool-fs" :kind :plugin :path "fs/tool-fs/eikonal.harness.fs.tool-fs.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.json" "eikonal.harness.llm.llm" "eikonal.harness.core.tools" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.core.system-prompt" "eikonal.harness.session.working-directory" "eikonal.harness.fs.fs" "eikonal.harness.fs.fs-patch" "eikonal.harness.sandbox.sandbox" "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.interaction.user-approval" "eikonal.harness.attachment.attachment")
   :plugins ("tool-fs")
   )
  (:name "eikonal.harness.fs.tool-fs-search" :kind :plugin :path "fs/tool-fs-search/eikonal.harness.fs.tool-fs-search.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.json" "eikonal.harness.util.output-retention" "eikonal.harness.util.home-paths" "eikonal.harness.util.timeout" "eikonal.harness.llm.llm" "eikonal.harness.core.tools" "eikonal.harness.core.system-prompt" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.subprocess.subprocess" "eikonal.harness.spill.spill")
   :plugins ("tool-fs-search")
   )
  (:name "eikonal.harness.fs.tool-str-replace-editor" :kind :plugin :path "fs/tool-str-replace-editor/eikonal.harness.fs.tool-str-replace-editor.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.json" "eikonal.harness.util.home-paths" "eikonal.harness.core.tools" "eikonal.harness.core.agent" "eikonal.harness.fs.fs" "eikonal.harness.sandbox.sandbox" "eikonal.harness.sandbox.sandbox-policy")
   :plugins ("tool-str-replace-editor")
   )
  (:name "eikonal.harness.goal.command-goal" :kind :plugin :path "goal/command-goal/eikonal.harness.goal.command-goal.asd"
   :depends-on ("cordis" "eikonal.harness.util.values" "eikonal.harness.llm.llm" "eikonal.harness.core.agent" "eikonal.harness.goal.goal" "eikonal.harness.interaction.commands")
   :plugins ("command-goal")
   )
  (:name "eikonal.harness.goal.goal" :kind :service :path "goal/goal/eikonal.harness.goal.goal.asd"
   :depends-on ("cordis" "cl-ppcre" "schemastery" "cosmokit" "eikonal.harness.util.json" "eikonal.harness.util.crypto" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.session.session-projection")
   :services ("goal-service")
   )
  (:name "eikonal.harness.goal.goal-round-driver" :kind :plugin :path "goal/goal-round-driver/eikonal.harness.goal.goal-round-driver.asd"
   :depends-on ("cordis" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.values" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.goal.goal")
   :plugins ("goal-round-driver")
   )
  (:name "eikonal.harness.goal.tool-goal" :kind :plugin :path "goal/tool-goal/eikonal.harness.goal.tool-goal.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.json" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "eikonal.harness.core.system-prompt" "eikonal.harness.goal.goal" "eikonal.harness.session.session-projection")
   :plugins ("tool-goal")
   )
  (:name "eikonal.harness.guard.repeat-tool-reminder" :kind :plugin :path "guard/repeat-tool-reminder/eikonal.harness.guard.repeat-tool-reminder.asd"
   :depends-on ("cordis" "eikonal.harness.util.json" "eikonal.harness.llm.llm")
   :plugins ("repeat-tool-reminder")
   )
  (:name "eikonal.harness.guard.timeout-policy" :kind :plugin :path "guard/timeout-policy/eikonal.harness.guard.timeout-policy.asd"
   :depends-on ("cordis" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.core.tools")
   :plugins ("timeout-policy")
   )
  (:name "eikonal.harness.host" :kind :umbrella :path "eikonal.harness.host.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.host.open-in-app" :kind :library :path "host/open-in-app/eikonal.harness.host.open-in-app.asd"
   :depends-on ("uiop" "eikonal.harness.util.home-paths")
   )
  (:name "eikonal.harness.identity.anonymous-user-id" :kind :library :path "identity/anonymous-user-id/eikonal.harness.identity.anonymous-user-id.asd"
   :depends-on ("eikonal.harness.util.home-paths" "eikonal.harness.util.crypto")
   )
  (:name "eikonal.harness.interaction.commands" :kind :service :path "interaction/commands/eikonal.harness.interaction.commands.asd"
   :depends-on ("cordis" "cl-ppcre" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.scope" "eikonal.harness.attachment.attachment" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.util.json")
   :services ("command-runtime")
   )
  (:name "eikonal.harness.interaction.permission-presets" :kind :service :path "interaction/permission-presets/eikonal.harness.interaction.permission-presets.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.interaction.user-approval" "eikonal.harness.shell.shell" "eikonal.harness.session.session-projection" "eikonal.harness.settings.settings" "eikonal.harness.interaction.commands")
   :services ("permission-preset-service")
   )
  (:name "eikonal.harness.interaction.tool-ask-user" :kind :plugin :path "interaction/tool-ask-user/eikonal.harness.interaction.tool-ask-user.asd"
   :depends-on ("cordis" "eikonal.harness.core.tools" "eikonal.harness.interaction.user-questions" "eikonal.harness.util.json")
   :plugins ("tool-ask-user")
   )
  (:name "eikonal.harness.interaction.user-approval" :kind :service :path "interaction/user-approval/eikonal.harness.interaction.user-approval.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.scope" "eikonal.harness.core.system-prompt" "eikonal.harness.llm.llm" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.session.session-projection")
   :services ("approval-service")
   )
  (:name "eikonal.harness.interaction.user-questions" :kind :service :path "interaction/user-questions/eikonal.harness.interaction.user-questions.asd"
   :depends-on ("cordis" "eikonal.harness.core.agent" "eikonal.harness.session.session-projection" "eikonal.harness.core.scope" "eikonal.harness.llm.llm" "eikonal.harness.util.timeout")
   :services ("user-question-service")
   )
  (:name "eikonal.harness.jobs.jobs" :kind :service :path "jobs/jobs/eikonal.harness.jobs.jobs.asd"
   :depends-on ("cordis" "eikonal.harness.util.threads")
   :services ("job-registry")
   )
  (:name "eikonal.harness.jobs.jobs-local" :kind :service :path "jobs/jobs-local/eikonal.harness.jobs.jobs-local.asd"
   :depends-on ("cordis" "schemastery" "cosmokit" "eikonal.harness.jobs.jobs" "eikonal.harness.core.scope" "eikonal.harness.core.agent" "eikonal.harness.session.session-projection" "eikonal.harness.util.timeout")
   :services ("local-job-registry")
   )
  (:name "eikonal.harness.jobs.tool-jobs" :kind :plugin :path "jobs/tool-jobs/eikonal.harness.jobs.tool-jobs.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.json" "eikonal.harness.util.output-retention" "eikonal.harness.llm.llm" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.core.agent-loop" "eikonal.harness.session.session-projection" "eikonal.harness.core.tools" "eikonal.harness.core.system-prompt" "eikonal.harness.jobs.jobs")
   :plugins ("tool-jobs")
   )
  (:name "eikonal.harness.llm.deepseek-llm-api-extensions" :kind :service :path "llm/deepseek-llm-api-extensions/eikonal.harness.llm.deepseek-llm-api-extensions.asd"
   :depends-on ("cordis" "eikonal.harness.util.timeout" "eikonal.harness.util.values")
   :services ("deepseek-llm-api-extensions")
   )
  (:name "eikonal.harness.llm.llm" :kind :service :path "llm/llm/eikonal.harness.llm.llm.asd"
   :depends-on ("eikonal.harness.util.values" "eikonal.harness.util.crypto" "eikonal.harness.util.timeout" "eikonal.harness.util.json" "cordis" "schemastery" "cl-ppcre")
   :services ("llm-runtime")
   )
  (:name "eikonal.harness.llm.llm-deepseek" :kind :plugin :path "llm/llm-deepseek/eikonal.harness.llm.llm-deepseek.asd"
   :depends-on ("eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.util.http" "eikonal.harness.util.atomic-write" "eikonal.harness.util.home-paths" "eikonal.harness.util.launch-environment" "eikonal.harness.llm.llm" "eikonal.harness.llm.deepseek-llm-api-extensions" "eikonal.harness.settings.settings" "eikonal.harness.credentials.credentials" "eikonal.harness.identity.anonymous-user-id" "cosmokit" "schemastery" "cl-ppcre")
   :plugins ("llm-deepseek")
   )
  (:name "eikonal.harness.llm.llm-deepseek-account" :kind :library :path "llm/llm-deepseek-account/eikonal.harness.llm.llm-deepseek-account.asd"
   :depends-on ("cordis" "eikonal.harness.llm.llm" "eikonal.harness.llm.llm-deepseek" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.llm.llm-deepseek-api-key" :kind :library :path "llm/llm-deepseek-api-key/eikonal.harness.llm.llm-deepseek-api-key.asd"
   :depends-on ("eikonal.harness.llm.llm" "eikonal.harness.llm.llm-deepseek" "eikonal.harness.credentials.credentials")
   )
  (:name "eikonal.harness.llm.llm-retry" :kind :plugin :path "llm/llm-retry/eikonal.harness.llm.llm-retry.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.llm.llm" "eikonal.harness.session.session-projection" "eikonal.harness.util.crypto" "eikonal.harness.util.timeout")
   :plugins ("llm-retry")
   )
  (:name "eikonal.harness.llm.token-meter" :kind :service :path "llm/token-meter/eikonal.harness.llm.token-meter.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.core.session" "eikonal.harness.session.session-projection" "eikonal.harness.llm.llm" "eikonal.harness.compaction.compaction-basic")
   :services ("token-meter-runtime")
   )
  (:name "eikonal.harness.lsp.lsp" :kind :library :path "lsp/lsp/eikonal.harness.lsp.lsp.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.lsp.lsp-stdio" :kind :library :path "lsp/lsp-stdio/eikonal.harness.lsp.lsp-stdio.asd"
   :depends-on ("uiop" "eikonal.harness.util.json" "eikonal.harness.util.buffer" "eikonal.harness.util.closed-set")
   )
  (:name "eikonal.harness.lsp.tool-lsp" :kind :library :path "lsp/tool-lsp/eikonal.harness.lsp.tool-lsp.asd"
   :depends-on ("uiop" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.mcp.mcp-client" :kind :library :path "mcp/mcp-client/eikonal.harness.mcp.mcp-client.asd"
   :depends-on ("uiop" "cl-ppcre" "eikonal.harness.util.crypto" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.mcp.mcp-resources" :kind :service :path "mcp/mcp-resources/eikonal.harness.mcp.mcp-resources.asd"
   :depends-on ("cordis" "eikonal.harness.core.scope" "eikonal.harness.core.system-prompt" "eikonal.harness.core.tools" "eikonal.harness.util.json")
   :services ("mcp-resource-runtime")
   )
  (:name "eikonal.harness.plan.plan-mode" :kind :service :path "plan/plan-mode/eikonal.harness.plan.plan-mode.asd"
   :depends-on ("cordis" "cl-ppcre" "schemastery" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "eikonal.harness.core.system-prompt" "eikonal.harness.session.session-projection")
   :services ("plan-mode-controller")
   )
  (:name "eikonal.harness.preset.agent-preset" :kind :plugin :path "preset/agent-preset/eikonal.harness.preset.agent-preset.asd"
   :depends-on ("cordis" "schemastery" "cordis-loader" "eikonal.harness.preset.agent-preset-registry")
   :plugins ("agent-preset-plugin")
   )
  (:name "eikonal.harness.preset.agent-preset-integration" :kind :library :path "preset/agent-preset-integration/eikonal.harness.preset.agent-preset-integration.asd"
   :depends-on ("eikonal.harness.preset.agent-preset-registry" "eikonal.harness.subagent.subagent")
   )
  (:name "eikonal.harness.preset.agent-preset-registry" :kind :service :path "preset/agent-preset-registry/eikonal.harness.preset.agent-preset-registry.asd"
   :depends-on ("eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.session.session-projection" "eikonal.harness.util.json" "eikonal.harness.core.scope" "cordis" "cordis-loader" "schemastery")
   :services ("agent-presets-service")
   )
  (:name "eikonal.harness.preset.persona" :kind :plugin :path "preset/persona/eikonal.harness.preset.persona.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.system-prompt")
   :plugins ("persona")
   )
  (:name "eikonal.harness.ptc-runtime.ptc-runtime" :kind :service :path "ptc-runtime/ptc-runtime/eikonal.harness.ptc-runtime.ptc-runtime.asd"
   :depends-on ("cordis" "cl-ppcre")
   :services ("ptc-runtime")
   )
  (:name "eikonal.harness.ptc-runtime.ptc-runtime-node" :kind :library :path "ptc-runtime/ptc-runtime-node/eikonal.harness.ptc-runtime.ptc-runtime-node.asd"
   :depends-on ("uiop" "eikonal.harness.util.json" "eikonal.harness.util.buffer")
   )
  (:name "eikonal.harness.sandbox.sandbox" :kind :service :path "sandbox/sandbox/eikonal.harness.sandbox.sandbox.asd"
   :depends-on ("cordis" "eikonal.harness.llm.llm" "eikonal.harness.util.values" "uiop")
   :services ("sandbox-provider")
   )
  (:name "eikonal.harness.sandbox.sandbox-local" :kind :service :path "sandbox/sandbox-local/eikonal.harness.sandbox.sandbox-local.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.sandbox.sandbox" "eikonal.harness.util.values" "eikonal.harness.util.timeout" "uiop")
   :services ("local-sandbox-provider")
   )
  (:name "eikonal.harness.sandbox.sandbox-policy" :kind :service :path "sandbox/sandbox-policy/eikonal.harness.sandbox.sandbox-policy.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.system-prompt" "eikonal.harness.session.session-projection" "eikonal.harness.util.home-paths" "eikonal.harness.util.json" "uiop")
   :services ("sandbox-policy")
   )
  (:name "eikonal.harness.schedule.schedule" :kind :library :path "schedule/schedule/eikonal.harness.schedule.schedule.asd"
   :depends-on ("cl-ppcre" "uiop" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.util.time")
   )
  (:name "eikonal.harness.schedule.schedule-runtime" :kind :library :path "schedule/schedule-runtime/eikonal.harness.schedule.schedule-runtime.asd"
   :depends-on ("cordis" "eikonal.harness.util.json" "eikonal.harness.util.crypto" "eikonal.harness.core.session" "eikonal.harness.llm.llm" "eikonal.harness.schedule.schedule" "cosmokit")
   )
  (:name "eikonal.harness.schedule.tool-schedule" :kind :library :path "schedule/tool-schedule/eikonal.harness.schedule.tool-schedule.asd"
   :depends-on ("uiop" "cordis" "eikonal.harness.util.json" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "eikonal.harness.schedule.schedule" "eikonal.harness.schedule.schedule-runtime" "cosmokit")
   )
  (:name "eikonal.harness.sdk.protocol" :kind :library :path "sdk/protocol/eikonal.harness.sdk.protocol.asd"
   :depends-on ("eikonal.harness.jobs.jobs" "eikonal.harness.util.crypto" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.threads")
   )
  (:name "eikonal.harness.session-query.session-query" :kind :library :path "session-query/session-query/eikonal.harness.session-query.session-query.asd"
   :depends-on ("cl-ppcre" "uiop" "eikonal.harness.core.session")
   )
  (:name "eikonal.harness.session-query.session-query-sqlite" :kind :library :path "session-query/session-query-sqlite/eikonal.harness.session-query.session-query-sqlite.asd"
   :depends-on ("uiop" "eikonal.harness.util.closed-set")
   )
  (:name "eikonal.harness.session.session-checkpoint-policy" :kind :plugin :path "session/session-checkpoint-policy/eikonal.harness.session.session-checkpoint-policy.asd"
   :depends-on ("cordis" "eikonal.harness.core.session" "eikonal.harness.session.session-persistence" "eikonal.harness.core.tools" "eikonal.harness.core.agent" "eikonal.harness.llm.llm" "eikonal.harness.util.timeout")
   :plugins ("session-checkpoint-policy")
   )
  (:name "eikonal.harness.session.session-format" :kind :library :path "session/session-format/eikonal.harness.session.session-format.asd"
   :depends-on ("eikonal.harness.util.values" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.session.session-format-catalog" :kind :library :path "session/session-format-catalog/eikonal.harness.session.session-format-catalog.asd"
   :depends-on ("eikonal.harness.session.session-format" "eikonal.harness.session.session-format-v0-to-v1" "eikonal.harness.session.session-format-v1-to-v2" "eikonal.harness.session.session-format-v2-to-v3" "eikonal.harness.session.session-format-v3-to-v4" "eikonal.harness.core.session" "eikonal.harness.compaction.compaction-image-offload")
   )
  (:name "eikonal.harness.session.session-format-v0-to-v1" :kind :library :path "session/session-format-v0-to-v1/eikonal.harness.session.session-format-v0-to-v1.asd"
   :depends-on ("eikonal.harness.session.session-format" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.util.home-paths")
   )
  (:name "eikonal.harness.session.session-format-v1-to-v2" :kind :library :path "session/session-format-v1-to-v2/eikonal.harness.session.session-format-v1-to-v2.asd"
   :depends-on ("eikonal.harness.session.session-format" "eikonal.harness.session.session-format-v0-to-v1" "eikonal.harness.util.home-paths" "eikonal.harness.llm.llm")
   )
  (:name "eikonal.harness.session.session-format-v2-to-v3" :kind :library :path "session/session-format-v2-to-v3/eikonal.harness.session.session-format-v2-to-v3.asd"
   :depends-on ("eikonal.harness.session.session-format" "eikonal.harness.session.session-format-v0-to-v1" "eikonal.harness.session.session-format-v1-to-v2" "eikonal.harness.util.json" "sb-md5")
   )
  (:name "eikonal.harness.session.session-format-v3-to-v4" :kind :library :path "session/session-format-v3-to-v4/eikonal.harness.session.session-format-v3-to-v4.asd"
   :depends-on ("eikonal.harness.util.json" "eikonal.harness.util.values" "eikonal.harness.util.home-paths" "eikonal.harness.session.session-format" "eikonal.harness.session.session-format-v2-to-v3" "eikonal.harness.session.session-format-v1-to-v2")
   )
  (:name "eikonal.harness.session.session-log-deepseek" :kind :plugin :path "session/session-log-deepseek/eikonal.harness.session.session-log-deepseek.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.session" "eikonal.harness.util.json" "eikonal.harness.llm.deepseek-llm-api-extensions")
   :plugins ("session-log-deepseek")
   )
  (:name "eikonal.harness.session.session-log-export" :kind :library :path "session/session-log-export/eikonal.harness.session.session-log-export.asd"
   :depends-on ("uiop" "eikonal.harness.util.json" "eikonal.harness.core.session" "eikonal.harness.session.session-format")
   )
  (:name "eikonal.harness.session.session-persistence" :kind :service :path "session/session-persistence/eikonal.harness.session.session-persistence.asd"
   :depends-on ("cordis" "eikonal.harness.util.values" "eikonal.harness.core.session")
   :services ("session-persistence")
   )
  (:name "eikonal.harness.session.session-persistence-jsonl" :kind :service :path "session/session-persistence-jsonl/eikonal.harness.session.session-persistence-jsonl.asd"
   :depends-on ("cffi" "cordis" "schemastery" "eikonal.harness.util.json" "eikonal.harness.util.values" "eikonal.harness.util.home-paths" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.session.session-format" "eikonal.harness.session.session-format-catalog" "eikonal.harness.session.session-format-v2-to-v3" "eikonal.harness.session.session-format-v3-to-v4" "eikonal.harness.session.session-persistence" "eikonal.harness.util.threads")
   :services ("jsonl-session-persistence")
   )
  (:name "eikonal.harness.session.session-projection" :kind :service :path "session/session-projection/eikonal.harness.session.session-projection.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.core.session")
   :services ("session-projection-registry")
   )
  (:name "eikonal.harness.session.session-projection-cache" :kind :service :path "session/session-projection-cache/eikonal.harness.session.session-projection-cache.asd"
   :depends-on ("cordis" "schemastery" "cosmokit" "eikonal.harness.core.session" "eikonal.harness.session.session-projection" "eikonal.harness.storage.storage-domain" "eikonal.harness.util.json" "eikonal.harness.util.values")
   :services ("session-projection-cache")
   )
  (:name "eikonal.harness.session.session-title" :kind :service :path "session/session-title/eikonal.harness.session.session-title.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.session.session-projection" "eikonal.harness.llm.llm" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "cl-ppcre")
   :services ("session-title")
   )
  (:name "eikonal.harness.session.session-title-first-prompt-llm" :kind :plugin :path "session/session-title-first-prompt-llm/eikonal.harness.session.session-title-first-prompt-llm.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.session" "eikonal.harness.session.session-title" "eikonal.harness.session.session-title-llm" "eikonal.harness.llm.llm")
   :plugins ("session-title-first-prompt-llm")
   )
  (:name "eikonal.harness.session.session-title-llm" :kind :library :path "session/session-title-llm/eikonal.harness.session.session-title-llm.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.session" "eikonal.harness.session.session-title" "eikonal.harness.llm.llm" "eikonal.harness.util.json" "eikonal.harness.util.timeout")
   )
  (:name "eikonal.harness.session.tool-working-directory" :kind :plugin :path "session/tool-working-directory/eikonal.harness.session.tool-working-directory.asd"
   :depends-on ("schemastery" "eikonal.harness.core.tools" "eikonal.harness.session.working-directory" "eikonal.harness.util.json")
   :plugins ("tool-working-directory")
   )
  (:name "eikonal.harness.session.working-directory" :kind :service :path "session/working-directory/eikonal.harness.session.working-directory.asd"
   :depends-on ("eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.llm.llm" "eikonal.harness.fs.fs" "eikonal.harness.util.home-paths" "eikonal.harness.util.timeout" "eikonal.harness.session.session-projection" "eikonal.harness.core.system-prompt")
   :services ("working-directory-service")
   )
  (:name "eikonal.harness.settings.settings" :kind :service :path "settings/settings/eikonal.harness.settings.settings.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.values" "eikonal.harness.util.json" "cl-ppcre" "eikonal.harness.util.atomic-write" "eikonal.harness.util.home-paths")
   :services ("settings" "settings-file")
   )
  (:name "eikonal.harness.shell.bash-local" :kind :service :path "shell/bash-local/eikonal.harness.shell.bash-local.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.shell.shell" "eikonal.harness.subprocess.subprocess" "eikonal.harness.settings.settings" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.threads")
   :services ("local-bash-executor")
   )
  (:name "eikonal.harness.shell.bash-sandbox" :kind :service :path "shell/bash-sandbox/eikonal.harness.shell.bash-sandbox.asd"
   :depends-on ("cordis" "eikonal.harness.shell.shell" "eikonal.harness.shell.bash-local" "eikonal.harness.sandbox.sandbox" "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.subprocess.subprocess")
   :services ("sandbox-bash-executor")
   )
  (:name "eikonal.harness.shell.shell" :kind :service :path "shell/shell/eikonal.harness.shell.shell.asd"
   :depends-on ("cordis" "eikonal.harness.subprocess.subprocess")
   :services ("shell-executor")
   )
  (:name "eikonal.harness.shell.shell-env" :kind :plugin :path "shell/shell-env/eikonal.harness.shell.shell-env.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.shell.shell" "eikonal.harness.util.home-paths" "eikonal.harness.core.agent" "eikonal.harness.core.session")
   :plugins ("shell-env")
   :services ("shell-env-registry")
   )
  (:name "eikonal.harness.shell.tool-bash" :kind :plugin :path "shell/tool-bash/eikonal.harness.shell.tool-bash.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.tools" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.core.system-prompt" "eikonal.harness.shell.shell" "eikonal.harness.shell.shell-env" "eikonal.harness.sandbox.sandbox" "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.interaction.user-approval" "eikonal.harness.jobs.jobs" "eikonal.harness.util.timeout" "eikonal.harness.util.home-paths" "eikonal.harness.util.json" "eikonal.harness.util.threads")
   :plugins ("tool-bash")
   )
  (:name "eikonal.harness.shell.tool-bash-persistent" :kind :plugin :path "shell/tool-bash-persistent/eikonal.harness.shell.tool-bash-persistent.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.tools" "eikonal.harness.terminal.terminal" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.util.threads")
   :plugins ("tool-bash-persistent")
   )
  (:name "eikonal.harness.skill.skill" :kind :service :path "skill/skill/eikonal.harness.skill.skill.asd"
   :depends-on ("cordis" "cl-ppcre" "schemastery" "eikonal.harness.core.scope" "eikonal.harness.util.timeout" "eikonal.harness.util.json")
   :services ("skill-registry")
   )
  (:name "eikonal.harness.skill.skill-badge" :kind :plugin :path "skill/skill-badge/eikonal.harness.skill.skill-badge.asd"
   :depends-on ("cordis" "eikonal.harness.skill.skill")
   :plugins ("skill-badge")
   )
  (:name "eikonal.harness.skill.skill-filesystem" :kind :plugin :path "skill/skill-filesystem/eikonal.harness.skill.skill-filesystem.asd"
   :depends-on ("cordis" "cl-ppcre" "schemastery" "sb-posix" "eikonal.harness.skill.skill" "eikonal.harness.fs.fs" "eikonal.harness.fs.fs-local" "eikonal.harness.llm.llm" "eikonal.harness.util.home-paths" "eikonal.harness.util.timeout")
   :plugins ("skill-filesystem")
   )
  (:name "eikonal.harness.skill.tool-skill" :kind :plugin :path "skill/tool-skill/eikonal.harness.skill.tool-skill.asd"
   :depends-on ("cordis" "cl-ppcre" "sb-md5" "schemastery" "eikonal.harness.skill.skill" "eikonal.harness.core.tools" "eikonal.harness.core.agent" "eikonal.harness.session.session-projection" "eikonal.harness.core.session" "eikonal.harness.llm.llm" "eikonal.harness.util.json" "eikonal.harness.util.timeout")
   :plugins ("tool-skill")
   )
  (:name "eikonal.harness.skill.tool-workspace-dependencies" :kind :library :path "skill/tool-workspace-dependencies/eikonal.harness.skill.tool-workspace-dependencies.asd"
   :depends-on ("eikonal.harness.util.json" "cl-ppcre")
   )
  (:name "eikonal.harness.spill.spill" :kind :service :path "spill/spill/eikonal.harness.spill.spill.asd"
   :depends-on ("cordis")
   :services ("spill-store")
   )
  (:name "eikonal.harness.spill.spill-local" :kind :service :path "spill/spill-local/eikonal.harness.spill.spill-local.asd"
   :depends-on ("cordis" "eikonal.harness.spill.spill" "eikonal.harness.util.crypto" "eikonal.harness.fs.fs-local" "schemastery")
   :services ("local-spill-store")
   )
  (:name "eikonal.harness.spill.spill-policy" :kind :plugin :path "spill/spill-policy/eikonal.harness.spill.spill-policy.asd"
   :depends-on ("eikonal.harness.util.output-retention" "eikonal.harness.spill.spill" "eikonal.harness.llm.llm" "eikonal.harness.llm.token-meter" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "cordis" "schemastery")
   :plugins ("spill-policy")
   )
  (:name "eikonal.harness.ssh.fs-ssh" :kind :library :path "ssh/fs-ssh/eikonal.harness.ssh.fs-ssh.asd"
   :depends-on ("uiop" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.ssh.ssh" :kind :library :path "ssh/ssh/eikonal.harness.ssh.ssh.asd"
   :depends-on ("uiop" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.ssh.ssh-helper-runtime" :kind :library :path "ssh/ssh-helper-runtime/eikonal.harness.ssh.ssh-helper-runtime.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.ssh.subprocess-ssh" :kind :library :path "ssh/subprocess-ssh/eikonal.harness.ssh.subprocess-ssh.asd"
   :depends-on ("uiop" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.storage.storage" :kind :service :path "storage/storage/eikonal.harness.storage.storage.asd"
   :depends-on ("cordis")
   :services ("storage")
   )
  (:name "eikonal.harness.storage.storage-domain" :kind :library :path "storage/storage-domain/eikonal.harness.storage.storage-domain.asd"
   :depends-on ("cordis" "schemastery" "cosmokit" "eikonal.harness.storage.storage" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.storage.storage-json" :kind :plugin :path "storage/storage-json/eikonal.harness.storage.storage-json.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.storage.storage" "eikonal.harness.util.json")
   :plugins ("storage-json")
   )
  (:name "eikonal.harness.storage.storage-sqlite" :kind :library :path "storage/storage-sqlite/eikonal.harness.storage.storage-sqlite.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.subagent.subagent" :kind :service :path "subagent/subagent/eikonal.harness.subagent.subagent.asd"
   :depends-on ("cordis" "alexandria" "cl-ppcre" "schemastery" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.scope" "eikonal.harness.preset.agent-preset-registry" "eikonal.harness.llm.llm" "eikonal.harness.core.tools" "eikonal.harness.attachment.attachment" "eikonal.harness.core.system-prompt" "eikonal.harness.jobs.jobs" "eikonal.harness.session.session-projection" "eikonal.harness.session.session-projection-cache" "eikonal.harness.session.session-persistence" "eikonal.harness.settings.settings" "eikonal.harness.sandbox.sandbox" "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.interaction.user-approval" "eikonal.harness.interaction.permission-presets" "eikonal.harness.util.values" "eikonal.harness.util.json" "eikonal.harness.util.chunked-list" "eikonal.harness.util.crypto" "eikonal.harness.util.home-paths" "eikonal.harness.session.working-directory" "eikonal.harness.util.timeout" "eikonal.harness.util.threads")
   :services ("subagent-runtime")
   )
  (:name "eikonal.harness.subagent.subagent-acp" :kind :plugin :path "subagent/subagent-acp/eikonal.harness.subagent.subagent-acp.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.jobs.jobs" "eikonal.harness.llm.llm" "eikonal.harness.sdk.protocol" "eikonal.harness.subagent.subagent" "eikonal.harness.subprocess.subprocess" "eikonal.harness.util.crypto" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.threads")
   :plugins ("subagent-acp")
   )
  (:name "eikonal.harness.subagent.subagent-codex" :kind :plugin :path "subagent/subagent-codex/eikonal.harness.subagent.subagent-codex.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.jobs.jobs" "eikonal.harness.llm.llm" "eikonal.harness.sdk.protocol" "eikonal.harness.subagent.subagent" "eikonal.harness.subprocess.subprocess" "eikonal.harness.util.crypto" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.threads")
   :plugins ("subagent-codex")
   )
  (:name "eikonal.harness.subagent.subagent-fork-in-process" :kind :plugin :path "subagent/subagent-fork-in-process/eikonal.harness.subagent.subagent-fork-in-process.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.subagent.subagent")
   :plugins ("subagent-fork-in-process")
   )
  (:name "eikonal.harness.subagent.subagent-spawn-in-process" :kind :plugin :path "subagent/subagent-spawn-in-process/eikonal.harness.subagent.subagent-spawn-in-process.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.subagent.subagent")
   :plugins ("subagent-spawn-in-process")
   )
  (:name "eikonal.harness.subagent.tool-subagent" :kind :plugin :path "subagent/tool-subagent/eikonal.harness.subagent.tool-subagent.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.core.system-prompt" "eikonal.harness.core.tools" "eikonal.harness.jobs.jobs" "eikonal.harness.llm.llm" "eikonal.harness.session.session-projection" "eikonal.harness.settings.settings" "eikonal.harness.subagent.subagent" "eikonal.harness.preset.agent-preset-registry" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.threads")
   :plugins ("tool-subagent")
   :services ("subagent-model-selection-config")
   )
  (:name "eikonal.harness.subagent.tool-subagent-control" :kind :plugin :path "subagent/tool-subagent-control/eikonal.harness.subagent.tool-subagent-control.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "eikonal.harness.subagent.subagent")
   :plugins ("tool-subagent-control" "tool-subagent-list-agents")
   )
  (:name "eikonal.harness.subprocess.subprocess" :kind :service :path "subprocess/subprocess/eikonal.harness.subprocess.subprocess.asd"
   :depends-on ("cordis")
   :services ("subprocess-runtime")
   )
  (:name "eikonal.harness.subprocess.subprocess-local" :kind :service :path "subprocess/subprocess-local/eikonal.harness.subprocess.subprocess-local.asd"
   :depends-on ("cordis" "eikonal.harness.subprocess.subprocess" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.util.threads")
   :services ("local-subprocess-runtime")
   )
  (:name "eikonal.harness.telemetry.otel" :kind :library :path "telemetry/otel/eikonal.harness.telemetry.otel.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.terminal.terminal" :kind :service :path "terminal/terminal/eikonal.harness.terminal.terminal.asd"
   :depends-on ("cordis" "eikonal.harness.core.agent" "eikonal.harness.util.timeout")
   :services ("terminal-session-service")
   )
  (:name "eikonal.harness.terminal.terminal-bash" :kind :plugin :path "terminal/terminal-bash/eikonal.harness.terminal.terminal-bash.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.terminal.terminal" "eikonal.harness.subprocess.subprocess" "eikonal.harness.sandbox.sandbox" "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.session.session-projection" "eikonal.harness.core.agent" "eikonal.harness.core.session" "eikonal.harness.util.timeout" "eikonal.harness.util.threads")
   :plugins ("terminal-bash")
   )
  (:name "eikonal.harness.test-support.agent-loop-testkit" :kind :library :path "test-support/agent-loop-testkit/eikonal.harness.test-support.agent-loop-testkit.asd"
   :depends-on ("cordis" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.agent-loop" "eikonal.harness.session.session-projection" "eikonal.harness.core.system-prompt" "eikonal.harness.core.tools" "eikonal.harness.core.tool-executor-native")
   )
  (:name "eikonal.harness.todo.tool-todo" :kind :plugin :path "todo/tool-todo/eikonal.harness.todo.tool-todo.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.llm.llm" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "eikonal.harness.session.session-projection" "eikonal.harness.util.json")
   :plugins ("tool-todo")
   )
  (:name "eikonal.harness.util.atomic-write" :kind :library :path "util/atomic-write/eikonal.harness.util.atomic-write.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.buffer" :kind :library :path "util/buffer/eikonal.harness.util.buffer.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.util.chunked-list" :kind :library :path "util/chunked-list/eikonal.harness.util.chunked-list.asd"
   :depends-on ("schemastery")
   )
  (:name "eikonal.harness.util.closed-set" :kind :library :path "util/closed-set/eikonal.harness.util.closed-set.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.util.code-language" :kind :library :path "util/code-language/eikonal.harness.util.code-language.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.crypto" :kind :library :path "util/crypto/eikonal.harness.util.crypto.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.deque" :kind :library :path "util/deque/eikonal.harness.util.deque.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.home-paths" :kind :library :path "util/home-paths/eikonal.harness.util.home-paths.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.http" :kind :library :path "util/http/eikonal.harness.util.http.asd"
   :depends-on ("dexador" "chunga" "babel" "eikonal.harness.util.threads")
   )
  (:name "eikonal.harness.util.json" :kind :library :path "util/json/eikonal.harness.util.json.asd"
   :depends-on ("com.inuoe.jzon" "cosmokit")
   )
  (:name "eikonal.harness.util.launch-environment" :kind :library :path "util/launch-environment/eikonal.harness.util.launch-environment.asd"
   :depends-on ("cordis")
   )
  (:name "eikonal.harness.util.lazy-require" :kind :library :path "util/lazy-require/eikonal.harness.util.lazy-require.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.official-bundles" :kind :library :path "util/official-bundles/eikonal.harness.util.official-bundles.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.output-retention" :kind :library :path "util/output-retention/eikonal.harness.util.output-retention.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.plugin-detail" :kind :library :path "util/plugin-detail/eikonal.harness.util.plugin-detail.asd"
   :depends-on ("quri" "eikonal.harness.util.json" "eikonal.harness.util.http" "eikonal.harness.util.timeout")
   )
  (:name "eikonal.harness.util.plugin-market-index" :kind :library :path "util/plugin-market-index/eikonal.harness.util.plugin-market-index.asd"
   :depends-on ("eikonal.harness.util.json" "cl-ppcre" "uiop")
   )
  (:name "eikonal.harness.util.test-support" :kind :library :path "util/test-support/eikonal.harness.util.test-support.asd"
   :depends-on ("uiop" "fiveam")
   )
  (:name "eikonal.harness.util.threads" :kind :library :path "util/threads/eikonal.harness.util.threads.asd"
   :depends-on ("bordeaux-threads")
   )
  (:name "eikonal.harness.util.time" :kind :library :path "util/time/eikonal.harness.util.time.asd"
   :depends-on ("cl-ppcre")
   )
  (:name "eikonal.harness.util.timeout" :kind :library :path "util/timeout/eikonal.harness.util.timeout.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.values" :kind :library :path "util/values/eikonal.harness.util.values.asd"
   :depends-on ()
   )
  (:name "eikonal.harness.util.workspace-path" :kind :library :path "util/workspace-path/eikonal.harness.util.workspace-path.asd"
   :depends-on ("uiop")
   )
  (:name "eikonal.harness.web.tool-web" :kind :plugin :path "web/tool-web/eikonal.harness.web.tool-web.asd"
   :depends-on ("cordis" "schemastery" "plump" "eikonal.harness.llm.llm" "eikonal.harness.core.tools" "eikonal.harness.core.system-prompt" "eikonal.harness.web.web" "eikonal.harness.util.json" "eikonal.harness.util.values" "eikonal.harness.util.timeout")
   :plugins ("tool-web")
   )
  (:name "eikonal.harness.web.web" :kind :service :path "web/web/eikonal.harness.web.web.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.llm.llm" "eikonal.harness.util.launch-environment")
   :services ("web-runtime")
   )
  (:name "eikonal.harness.web.web-fetch-http" :kind :plugin :path "web/web-fetch-http/eikonal.harness.web.web-fetch-http.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.web.web" "eikonal.harness.util.http" "eikonal.harness.util.timeout" "babel" "sb-bsd-sockets")
   :plugins ("web-fetch-http")
   )
  (:name "eikonal.harness.web.web-search-deepseek" :kind :plugin :path "web/web-search-deepseek/eikonal.harness.web.web-search-deepseek.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.web.web" "eikonal.harness.util.json" "eikonal.harness.util.http" "eikonal.harness.util.timeout" "eikonal.harness.util.launch-environment" "eikonal.harness.credentials.credentials" "eikonal.harness.settings.settings" "eikonal.harness.core.agent" "eikonal.harness.core.session")
   :plugins ("web-search-deepseek")
   )
  (:name "eikonal.harness.web.web-search-exa" :kind :plugin :path "web/web-search-exa/eikonal.harness.web.web-search-exa.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.http" "eikonal.harness.util.json" "eikonal.harness.util.launch-environment" "eikonal.harness.web.web")
   :plugins ("web-search-exa")
   )
  (:name "eikonal.harness.web.web-search-perplexity" :kind :plugin :path "web/web-search-perplexity/eikonal.harness.web.web-search-perplexity.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.http" "eikonal.harness.util.json" "eikonal.harness.util.launch-environment" "eikonal.harness.web.web")
   :plugins ("web-search-perplexity")
   )
  (:name "eikonal.harness.workflow.tool-workflow" :kind :plugin :path "workflow/tool-workflow/eikonal.harness.workflow.tool-workflow.asd"
   :depends-on ("cordis" "schemastery" "eikonal.harness.util.json" "eikonal.harness.util.values" "eikonal.harness.workflow.workflow" "eikonal.harness.workflow.workflow-ptc" "eikonal.harness.core.tools" "eikonal.harness.core.system-prompt" "uiop" "eikonal.harness.util.json")
   :plugins ("tool-workflow")
   )
  (:name "eikonal.harness.workflow.workflow" :kind :library :path "workflow/workflow/eikonal.harness.workflow.workflow.asd"
   :depends-on ("uiop" "cl-ppcre" "cordis" "eikonal.harness.util.json")
   )
  (:name "eikonal.harness.workflow.workflow-ptc" :kind :service :path "workflow/workflow-ptc/eikonal.harness.workflow.workflow-ptc.asd"
   :depends-on ("uiop" "cl-ppcre" "cordis" "schemastery" "eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.jobs.jobs" "eikonal.harness.subagent.subagent" "eikonal.harness.workflow.workflow")
   :services ("workflow-ptc")
   )
  (:name "eikonal.harness.workspace.workspace" :kind :library :path "workspace/workspace/eikonal.harness.workspace.workspace.asd"
   :depends-on ("uiop" "eikonal.harness.util.json")
   )
  (:name "schemastery" :kind :library :path "schemastery/schemastery.asd"
   :depends-on ("cosmokit" "cl-ppcre" "closer-mop")
   )
  ))
