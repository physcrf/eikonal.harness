# 插件清单 V0（system → plugin / service / library）

> 生成：`tools/plugins-inventory.py`（2026-11-07）。不加载 ASDF；分类只按
> 生产源码里是否出现 `defplugin` / `defservice`。

## 计数

| 类别 | 数量 |
|---|---|
| system | 212 |
| plugin | 53 |
| service | 57 |
| library | 100 |
| umbrella | 2 |
| test system | 209 |

## 实现清单

| system | 类别 | 目录 | 插件名 | 服务名 |
|---|---|---|---|---|
| `cordis` | library | `cordis/cordis.asd` | — | — |
| `cordis-include` | library | `cordis-include/cordis-include.asd` | — | — |
| `cordis-loader` | service | `cordis-loader/cordis-loader.asd` | — | loader |
| `cordis-logger-console` | plugin | `cordis-logger-console/cordis-logger-console.asd` | logger-console | — |
| `cordis-timer` | service | `cordis-timer/cordis-timer.asd` | — | timer |
| `cosmokit` | library | `cosmokit/cosmokit.asd` | — | — |
| `eikonal.harness` | umbrella | `eikonal.harness.asd` | — | — |
| `eikonal.harness.acp.acp` | library | `acp/acp/eikonal.harness.acp.acp.asd` | — | — |
| `eikonal.harness.api.account-controller` | library | `api/account-controller/eikonal.harness.api.account-controller.asd` | — | — |
| `eikonal.harness.api.job-controller` | library | `api/job-controller/eikonal.harness.api.job-controller.asd` | — | — |
| `eikonal.harness.api.remote-access` | library | `api/remote-access/eikonal.harness.api.remote-access.asd` | — | — |
| `eikonal.harness.apps.cli` | library | `apps/cli/eikonal.harness.apps.cli.asd` | — | — |
| `eikonal.harness.attachment.attachment` | service | `attachment/attachment/eikonal.harness.attachment.attachment.asd` | — | attachment-store |
| `eikonal.harness.attachment.attachment-local` | service | `attachment/attachment-local/eikonal.harness.attachment.attachment-local.asd` | — | local-attachment-store |
| `eikonal.harness.boot.app-boot` | library | `boot/app-boot/eikonal.harness.boot.app-boot.asd` | — | — |
| `eikonal.harness.boot.cmdline` | library | `boot/cmdline/eikonal.harness.boot.cmdline.asd` | — | — |
| `eikonal.harness.boot.config-editor` | library | `boot/config-editor/eikonal.harness.boot.config-editor.asd` | — | — |
| `eikonal.harness.boot.hmr` | library | `boot/hmr/eikonal.harness.boot.hmr.asd` | — | — |
| `eikonal.harness.boot.minimal` | library | `boot/minimal/eikonal.harness.boot.minimal.asd` | — | — |
| `eikonal.harness.boot.minimal-driver` | library | `boot/minimal-driver/eikonal.harness.boot.minimal-driver.asd` | — | — |
| `eikonal.harness.boot.plugin-compatibility` | library | `boot/plugin-compatibility/eikonal.harness.boot.plugin-compatibility.asd` | — | — |
| `eikonal.harness.boot.plugin-manager` | library | `boot/plugin-manager/eikonal.harness.boot.plugin-manager.asd` | — | — |
| `eikonal.harness.boot.standard-driver` | library | `boot/standard-driver/eikonal.harness.boot.standard-driver.asd` | — | — |
| `eikonal.harness.boot.turn` | library | `boot/turn/eikonal.harness.boot.turn.asd` | — | — |
| `eikonal.harness.compaction.command-compact` | plugin | `compaction/command-compact/eikonal.harness.compaction.command-compact.asd` | command-compact | — |
| `eikonal.harness.compaction.compaction` | service | `compaction/compaction/eikonal.harness.compaction.compaction.asd` | — | compaction-engine |
| `eikonal.harness.compaction.compaction-basic` | service | `compaction/compaction-basic/eikonal.harness.compaction.compaction-basic.asd` | — | basic-compaction-engine, token-meter |
| `eikonal.harness.compaction.compaction-image-offload` | plugin | `compaction/compaction-image-offload/eikonal.harness.compaction.compaction-image-offload.asd` | compaction-image-offload | — |
| `eikonal.harness.compaction.compaction-tool-result-pruner` | service | `compaction/compaction-tool-result-pruner/eikonal.harness.compaction.compaction-tool-result-pruner.asd` | — | tool-result-pruner |
| `eikonal.harness.computer-use.computer-use` | library | `computer-use/computer-use/eikonal.harness.computer-use.computer-use.asd` | — | — |
| `eikonal.harness.context.agent-instructions` | plugin | `context/agent-instructions/eikonal.harness.context.agent-instructions.asd` | agent-instructions | — |
| `eikonal.harness.context.harness-dev-context` | library | `context/harness-dev-context/eikonal.harness.context.harness-dev-context.asd` | — | — |
| `eikonal.harness.context.time-context` | library | `context/time-context/eikonal.harness.context.time-context.asd` | — | — |
| `eikonal.harness.core.agent` | service | `core/agent/eikonal.harness.core.agent.asd` | — | agent-registry |
| `eikonal.harness.core.agent-default-model` | service | `core/agent-default-model/eikonal.harness.core.agent-default-model.asd` | — | agent-default-model-config |
| `eikonal.harness.core.agent-loop` | service | `core/agent-loop/eikonal.harness.core.agent-loop.asd` | — | agent-loop-service |
| `eikonal.harness.core.agent-tool-presentation` | plugin | `core/agent-tool-presentation/eikonal.harness.core.agent-tool-presentation.asd` | tool-presentation | — |
| `eikonal.harness.core.scope` | library | `core/scope/eikonal.harness.core.scope.asd` | — | — |
| `eikonal.harness.core.session` | service | `core/session/eikonal.harness.core.session.asd` | — | session-store |
| `eikonal.harness.core.system-prompt` | service | `core/system-prompt/eikonal.harness.core.system-prompt.asd` | — | system-prompt |
| `eikonal.harness.core.tool-executor-native` | plugin | `core/tool-executor-native/eikonal.harness.core.tool-executor-native.asd` | native-tool-executor | — |
| `eikonal.harness.core.tool-executor-ptc` | plugin | `core/tool-executor-ptc/eikonal.harness.core.tool-executor-ptc.asd` | ptc-tool-executor | — |
| `eikonal.harness.core.tools` | service | `core/tools/eikonal.harness.core.tools.asd` | — | tool-runtime |
| `eikonal.harness.credentials.credentials` | service | `credentials/credentials/eikonal.harness.credentials.credentials.asd` | — | credentials |
| `eikonal.harness.credentials.credentials-local` | service | `credentials/credentials-local/eikonal.harness.credentials.credentials-local.asd` | — | credentials-local-provider |
| `eikonal.harness.credentials.deepseek-account` | library | `credentials/deepseek-account/eikonal.harness.credentials.deepseek-account.asd` | — | — |
| `eikonal.harness.credentials.deepseek-account-platform` | library | `credentials/deepseek-account-platform/eikonal.harness.credentials.deepseek-account-platform.asd` | — | — |
| `eikonal.harness.deliverables.tool-present` | plugin | `deliverables/tool-present/eikonal.harness.deliverables.tool-present.asd` | tool-present | — |
| `eikonal.harness.deliverables.workspace-changes` | library | `deliverables/workspace-changes/eikonal.harness.deliverables.workspace-changes.asd` | — | — |
| `eikonal.harness.experimental.agent-team` | library | `experimental/agent-team/eikonal.harness.experimental.agent-team.asd` | — | — |
| `eikonal.harness.experimental.api-speech-to-text` | library | `experimental/api-speech-to-text/eikonal.harness.experimental.api-speech-to-text.asd` | — | — |
| `eikonal.harness.experimental.auto-review` | plugin | `experimental/auto-review/eikonal.harness.experimental.auto-review.asd` | experimental-auto-review | — |
| `eikonal.harness.experimental.browser-use-runtime` | library | `experimental/browser-use-runtime/eikonal.harness.experimental.browser-use-runtime.asd` | — | — |
| `eikonal.harness.experimental.claude-code-mods` | service | `experimental/claude-code-mods/eikonal.harness.experimental.claude-code-mods.asd` | — | claude-code-mods-service |
| `eikonal.harness.experimental.client-ui-cot-translation` | library | `experimental/client-ui-cot-translation/eikonal.harness.experimental.client-ui-cot-translation.asd` | — | — |
| `eikonal.harness.experimental.hook-protocol` | library | `experimental/hook-protocol/eikonal.harness.experimental.hook-protocol.asd` | — | — |
| `eikonal.harness.experimental.hooks-claude-code` | library | `experimental/hooks-claude-code/eikonal.harness.experimental.hooks-claude-code.asd` | — | — |
| `eikonal.harness.experimental.hooks-codex` | library | `experimental/hooks-codex/eikonal.harness.experimental.hooks-codex.asd` | — | — |
| `eikonal.harness.experimental.ptc-runtime-python` | library | `experimental/ptc-runtime-python/eikonal.harness.experimental.ptc-runtime-python.asd` | — | — |
| `eikonal.harness.experimental.speech-to-text` | library | `experimental/speech-to-text/eikonal.harness.experimental.speech-to-text.asd` | — | — |
| `eikonal.harness.experimental.speech-to-text-sensevoice` | library | `experimental/speech-to-text-sensevoice/eikonal.harness.experimental.speech-to-text-sensevoice.asd` | — | — |
| `eikonal.harness.experimental.tool-ralph` | library | `experimental/tool-ralph/eikonal.harness.experimental.tool-ralph.asd` | — | — |
| `eikonal.harness.experimental.tool-session-query` | library | `experimental/tool-session-query/eikonal.harness.experimental.tool-session-query.asd` | — | — |
| `eikonal.harness.experimental.tool-terminal` | plugin | `experimental/tool-terminal/eikonal.harness.experimental.tool-terminal.asd` | tool-terminal | — |
| `eikonal.harness.experimental.tool-worktree` | plugin | `experimental/tool-worktree/eikonal.harness.experimental.tool-worktree.asd` | tool-worktree | — |
| `eikonal.harness.experimental.translator` | library | `experimental/translator/eikonal.harness.experimental.translator.asd` | — | — |
| `eikonal.harness.experimental.webhook` | library | `experimental/webhook/eikonal.harness.experimental.webhook.asd` | — | — |
| `eikonal.harness.experimental.webhook-github` | library | `experimental/webhook-github/eikonal.harness.experimental.webhook-github.asd` | — | — |
| `eikonal.harness.experimental.worktree` | service | `experimental/worktree/eikonal.harness.experimental.worktree.asd` | — | local-worktree-service |
| `eikonal.harness.extensions.tool-cordis` | library | `extensions/tool-cordis/eikonal.harness.extensions.tool-cordis.asd` | — | — |
| `eikonal.harness.feedback.command-feedback` | plugin | `feedback/command-feedback/eikonal.harness.feedback.command-feedback.asd` | command-feedback | session-feedback-service |
| `eikonal.harness.fs.fs` | service | `fs/fs/eikonal.harness.fs.fs.asd` | — | file-system |
| `eikonal.harness.fs.fs-local` | service | `fs/fs-local/eikonal.harness.fs.fs-local.asd` | — | local-file-system |
| `eikonal.harness.fs.fs-observation-policy` | plugin | `fs/fs-observation-policy/eikonal.harness.fs.fs-observation-policy.asd` | fs-observation-policy | — |
| `eikonal.harness.fs.fs-patch` | library | `fs/fs-patch/eikonal.harness.fs.fs-patch.asd` | — | — |
| `eikonal.harness.fs.fs-sandbox` | service | `fs/fs-sandbox/eikonal.harness.fs.fs-sandbox.asd` | — | sandboxed-file-system |
| `eikonal.harness.fs.tool-fs` | plugin | `fs/tool-fs/eikonal.harness.fs.tool-fs.asd` | tool-fs | — |
| `eikonal.harness.fs.tool-fs-search` | plugin | `fs/tool-fs-search/eikonal.harness.fs.tool-fs-search.asd` | tool-fs-search | — |
| `eikonal.harness.fs.tool-str-replace-editor` | plugin | `fs/tool-str-replace-editor/eikonal.harness.fs.tool-str-replace-editor.asd` | tool-str-replace-editor | — |
| `eikonal.harness.goal.command-goal` | plugin | `goal/command-goal/eikonal.harness.goal.command-goal.asd` | command-goal | — |
| `eikonal.harness.goal.goal` | service | `goal/goal/eikonal.harness.goal.goal.asd` | — | goal-service |
| `eikonal.harness.goal.goal-round-driver` | plugin | `goal/goal-round-driver/eikonal.harness.goal.goal-round-driver.asd` | goal-round-driver | — |
| `eikonal.harness.goal.tool-goal` | plugin | `goal/tool-goal/eikonal.harness.goal.tool-goal.asd` | tool-goal | — |
| `eikonal.harness.guard.repeat-tool-reminder` | plugin | `guard/repeat-tool-reminder/eikonal.harness.guard.repeat-tool-reminder.asd` | repeat-tool-reminder | — |
| `eikonal.harness.guard.timeout-policy` | plugin | `guard/timeout-policy/eikonal.harness.guard.timeout-policy.asd` | timeout-policy | — |
| `eikonal.harness.host` | umbrella | `eikonal.harness.host.asd` | — | — |
| `eikonal.harness.host.open-in-app` | library | `host/open-in-app/eikonal.harness.host.open-in-app.asd` | — | — |
| `eikonal.harness.identity.anonymous-user-id` | library | `identity/anonymous-user-id/eikonal.harness.identity.anonymous-user-id.asd` | — | — |
| `eikonal.harness.interaction.commands` | service | `interaction/commands/eikonal.harness.interaction.commands.asd` | — | command-runtime |
| `eikonal.harness.interaction.permission-presets` | service | `interaction/permission-presets/eikonal.harness.interaction.permission-presets.asd` | — | permission-preset-service |
| `eikonal.harness.interaction.tool-ask-user` | plugin | `interaction/tool-ask-user/eikonal.harness.interaction.tool-ask-user.asd` | tool-ask-user | — |
| `eikonal.harness.interaction.user-approval` | service | `interaction/user-approval/eikonal.harness.interaction.user-approval.asd` | — | approval-service |
| `eikonal.harness.interaction.user-questions` | service | `interaction/user-questions/eikonal.harness.interaction.user-questions.asd` | — | user-question-service |
| `eikonal.harness.jobs.jobs` | service | `jobs/jobs/eikonal.harness.jobs.jobs.asd` | — | job-registry |
| `eikonal.harness.jobs.jobs-local` | service | `jobs/jobs-local/eikonal.harness.jobs.jobs-local.asd` | — | local-job-registry |
| `eikonal.harness.jobs.tool-jobs` | plugin | `jobs/tool-jobs/eikonal.harness.jobs.tool-jobs.asd` | tool-jobs | — |
| `eikonal.harness.llm.deepseek-llm-api-extensions` | service | `llm/deepseek-llm-api-extensions/eikonal.harness.llm.deepseek-llm-api-extensions.asd` | — | deepseek-llm-api-extensions |
| `eikonal.harness.llm.llm` | service | `llm/llm/eikonal.harness.llm.llm.asd` | — | llm-runtime |
| `eikonal.harness.llm.llm-deepseek` | plugin | `llm/llm-deepseek/eikonal.harness.llm.llm-deepseek.asd` | llm-deepseek | — |
| `eikonal.harness.llm.llm-deepseek-account` | library | `llm/llm-deepseek-account/eikonal.harness.llm.llm-deepseek-account.asd` | — | — |
| `eikonal.harness.llm.llm-deepseek-api-key` | library | `llm/llm-deepseek-api-key/eikonal.harness.llm.llm-deepseek-api-key.asd` | — | — |
| `eikonal.harness.llm.llm-retry` | plugin | `llm/llm-retry/eikonal.harness.llm.llm-retry.asd` | llm-retry | — |
| `eikonal.harness.llm.token-meter` | service | `llm/token-meter/eikonal.harness.llm.token-meter.asd` | — | token-meter-runtime |
| `eikonal.harness.lsp.lsp` | library | `lsp/lsp/eikonal.harness.lsp.lsp.asd` | — | — |
| `eikonal.harness.lsp.lsp-stdio` | library | `lsp/lsp-stdio/eikonal.harness.lsp.lsp-stdio.asd` | — | — |
| `eikonal.harness.lsp.tool-lsp` | library | `lsp/tool-lsp/eikonal.harness.lsp.tool-lsp.asd` | — | — |
| `eikonal.harness.mcp.mcp-client` | library | `mcp/mcp-client/eikonal.harness.mcp.mcp-client.asd` | — | — |
| `eikonal.harness.mcp.mcp-resources` | service | `mcp/mcp-resources/eikonal.harness.mcp.mcp-resources.asd` | — | mcp-resource-runtime |
| `eikonal.harness.plan.plan-mode` | service | `plan/plan-mode/eikonal.harness.plan.plan-mode.asd` | — | plan-mode-controller |
| `eikonal.harness.preset.agent-preset` | plugin | `preset/agent-preset/eikonal.harness.preset.agent-preset.asd` | agent-preset-plugin | — |
| `eikonal.harness.preset.agent-preset-integration` | library | `preset/agent-preset-integration/eikonal.harness.preset.agent-preset-integration.asd` | — | — |
| `eikonal.harness.preset.agent-preset-registry` | service | `preset/agent-preset-registry/eikonal.harness.preset.agent-preset-registry.asd` | — | agent-presets-service |
| `eikonal.harness.preset.persona` | plugin | `preset/persona/eikonal.harness.preset.persona.asd` | persona | — |
| `eikonal.harness.ptc-runtime.ptc-runtime` | service | `ptc-runtime/ptc-runtime/eikonal.harness.ptc-runtime.ptc-runtime.asd` | — | ptc-runtime |
| `eikonal.harness.ptc-runtime.ptc-runtime-node` | library | `ptc-runtime/ptc-runtime-node/eikonal.harness.ptc-runtime.ptc-runtime-node.asd` | — | — |
| `eikonal.harness.sandbox.sandbox` | service | `sandbox/sandbox/eikonal.harness.sandbox.sandbox.asd` | — | sandbox-provider |
| `eikonal.harness.sandbox.sandbox-local` | service | `sandbox/sandbox-local/eikonal.harness.sandbox.sandbox-local.asd` | — | local-sandbox-provider |
| `eikonal.harness.sandbox.sandbox-policy` | service | `sandbox/sandbox-policy/eikonal.harness.sandbox.sandbox-policy.asd` | — | sandbox-policy |
| `eikonal.harness.schedule.schedule` | library | `schedule/schedule/eikonal.harness.schedule.schedule.asd` | — | — |
| `eikonal.harness.schedule.schedule-runtime` | library | `schedule/schedule-runtime/eikonal.harness.schedule.schedule-runtime.asd` | — | — |
| `eikonal.harness.schedule.tool-schedule` | library | `schedule/tool-schedule/eikonal.harness.schedule.tool-schedule.asd` | — | — |
| `eikonal.harness.sdk.protocol` | library | `sdk/protocol/eikonal.harness.sdk.protocol.asd` | — | — |
| `eikonal.harness.session-query.session-query` | library | `session-query/session-query/eikonal.harness.session-query.session-query.asd` | — | — |
| `eikonal.harness.session-query.session-query-sqlite` | library | `session-query/session-query-sqlite/eikonal.harness.session-query.session-query-sqlite.asd` | — | — |
| `eikonal.harness.session.session-checkpoint-policy` | plugin | `session/session-checkpoint-policy/eikonal.harness.session.session-checkpoint-policy.asd` | session-checkpoint-policy | — |
| `eikonal.harness.session.session-format` | library | `session/session-format/eikonal.harness.session.session-format.asd` | — | — |
| `eikonal.harness.session.session-format-catalog` | library | `session/session-format-catalog/eikonal.harness.session.session-format-catalog.asd` | — | — |
| `eikonal.harness.session.session-format-v0-to-v1` | library | `session/session-format-v0-to-v1/eikonal.harness.session.session-format-v0-to-v1.asd` | — | — |
| `eikonal.harness.session.session-format-v1-to-v2` | library | `session/session-format-v1-to-v2/eikonal.harness.session.session-format-v1-to-v2.asd` | — | — |
| `eikonal.harness.session.session-format-v2-to-v3` | library | `session/session-format-v2-to-v3/eikonal.harness.session.session-format-v2-to-v3.asd` | — | — |
| `eikonal.harness.session.session-format-v3-to-v4` | library | `session/session-format-v3-to-v4/eikonal.harness.session.session-format-v3-to-v4.asd` | — | — |
| `eikonal.harness.session.session-log-deepseek` | plugin | `session/session-log-deepseek/eikonal.harness.session.session-log-deepseek.asd` | session-log-deepseek | — |
| `eikonal.harness.session.session-log-export` | library | `session/session-log-export/eikonal.harness.session.session-log-export.asd` | — | — |
| `eikonal.harness.session.session-persistence` | service | `session/session-persistence/eikonal.harness.session.session-persistence.asd` | — | session-persistence |
| `eikonal.harness.session.session-persistence-jsonl` | service | `session/session-persistence-jsonl/eikonal.harness.session.session-persistence-jsonl.asd` | — | jsonl-session-persistence |
| `eikonal.harness.session.session-projection` | service | `session/session-projection/eikonal.harness.session.session-projection.asd` | — | session-projection-registry |
| `eikonal.harness.session.session-projection-cache` | service | `session/session-projection-cache/eikonal.harness.session.session-projection-cache.asd` | — | session-projection-cache |
| `eikonal.harness.session.session-title` | service | `session/session-title/eikonal.harness.session.session-title.asd` | — | session-title |
| `eikonal.harness.session.session-title-first-prompt-llm` | plugin | `session/session-title-first-prompt-llm/eikonal.harness.session.session-title-first-prompt-llm.asd` | session-title-first-prompt-llm | — |
| `eikonal.harness.session.session-title-llm` | library | `session/session-title-llm/eikonal.harness.session.session-title-llm.asd` | — | — |
| `eikonal.harness.session.tool-working-directory` | plugin | `session/tool-working-directory/eikonal.harness.session.tool-working-directory.asd` | tool-working-directory | — |
| `eikonal.harness.session.working-directory` | service | `session/working-directory/eikonal.harness.session.working-directory.asd` | — | working-directory-service |
| `eikonal.harness.settings.settings` | service | `settings/settings/eikonal.harness.settings.settings.asd` | — | settings, settings-file |
| `eikonal.harness.shell.bash-local` | service | `shell/bash-local/eikonal.harness.shell.bash-local.asd` | — | local-bash-executor |
| `eikonal.harness.shell.bash-sandbox` | service | `shell/bash-sandbox/eikonal.harness.shell.bash-sandbox.asd` | — | sandbox-bash-executor |
| `eikonal.harness.shell.shell` | service | `shell/shell/eikonal.harness.shell.shell.asd` | — | shell-executor |
| `eikonal.harness.shell.shell-env` | plugin | `shell/shell-env/eikonal.harness.shell.shell-env.asd` | shell-env | shell-env-registry |
| `eikonal.harness.shell.tool-bash` | plugin | `shell/tool-bash/eikonal.harness.shell.tool-bash.asd` | tool-bash | — |
| `eikonal.harness.shell.tool-bash-persistent` | plugin | `shell/tool-bash-persistent/eikonal.harness.shell.tool-bash-persistent.asd` | tool-bash-persistent | — |
| `eikonal.harness.skill.skill` | service | `skill/skill/eikonal.harness.skill.skill.asd` | — | skill-registry |
| `eikonal.harness.skill.skill-badge` | plugin | `skill/skill-badge/eikonal.harness.skill.skill-badge.asd` | skill-badge | — |
| `eikonal.harness.skill.skill-filesystem` | plugin | `skill/skill-filesystem/eikonal.harness.skill.skill-filesystem.asd` | skill-filesystem | — |
| `eikonal.harness.skill.tool-skill` | plugin | `skill/tool-skill/eikonal.harness.skill.tool-skill.asd` | tool-skill | — |
| `eikonal.harness.skill.tool-workspace-dependencies` | library | `skill/tool-workspace-dependencies/eikonal.harness.skill.tool-workspace-dependencies.asd` | — | — |
| `eikonal.harness.spill.spill` | service | `spill/spill/eikonal.harness.spill.spill.asd` | — | spill-store |
| `eikonal.harness.spill.spill-local` | service | `spill/spill-local/eikonal.harness.spill.spill-local.asd` | — | local-spill-store |
| `eikonal.harness.spill.spill-policy` | plugin | `spill/spill-policy/eikonal.harness.spill.spill-policy.asd` | spill-policy | — |
| `eikonal.harness.ssh.fs-ssh` | library | `ssh/fs-ssh/eikonal.harness.ssh.fs-ssh.asd` | — | — |
| `eikonal.harness.ssh.ssh` | library | `ssh/ssh/eikonal.harness.ssh.ssh.asd` | — | — |
| `eikonal.harness.ssh.ssh-helper-runtime` | library | `ssh/ssh-helper-runtime/eikonal.harness.ssh.ssh-helper-runtime.asd` | — | — |
| `eikonal.harness.ssh.subprocess-ssh` | library | `ssh/subprocess-ssh/eikonal.harness.ssh.subprocess-ssh.asd` | — | — |
| `eikonal.harness.storage.storage` | service | `storage/storage/eikonal.harness.storage.storage.asd` | — | storage |
| `eikonal.harness.storage.storage-domain` | library | `storage/storage-domain/eikonal.harness.storage.storage-domain.asd` | — | — |
| `eikonal.harness.storage.storage-json` | plugin | `storage/storage-json/eikonal.harness.storage.storage-json.asd` | storage-json | — |
| `eikonal.harness.storage.storage-sqlite` | library | `storage/storage-sqlite/eikonal.harness.storage.storage-sqlite.asd` | — | — |
| `eikonal.harness.subagent.subagent` | service | `subagent/subagent/eikonal.harness.subagent.subagent.asd` | — | subagent-runtime |
| `eikonal.harness.subagent.subagent-acp` | plugin | `subagent/subagent-acp/eikonal.harness.subagent.subagent-acp.asd` | subagent-acp | — |
| `eikonal.harness.subagent.subagent-codex` | plugin | `subagent/subagent-codex/eikonal.harness.subagent.subagent-codex.asd` | subagent-codex | — |
| `eikonal.harness.subagent.subagent-fork-in-process` | plugin | `subagent/subagent-fork-in-process/eikonal.harness.subagent.subagent-fork-in-process.asd` | subagent-fork-in-process | — |
| `eikonal.harness.subagent.subagent-spawn-in-process` | plugin | `subagent/subagent-spawn-in-process/eikonal.harness.subagent.subagent-spawn-in-process.asd` | subagent-spawn-in-process | — |
| `eikonal.harness.subagent.tool-subagent` | plugin | `subagent/tool-subagent/eikonal.harness.subagent.tool-subagent.asd` | tool-subagent | subagent-model-selection-config |
| `eikonal.harness.subagent.tool-subagent-control` | plugin | `subagent/tool-subagent-control/eikonal.harness.subagent.tool-subagent-control.asd` | tool-subagent-control, tool-subagent-list-agents | — |
| `eikonal.harness.subprocess.subprocess` | service | `subprocess/subprocess/eikonal.harness.subprocess.subprocess.asd` | — | subprocess-runtime |
| `eikonal.harness.subprocess.subprocess-local` | service | `subprocess/subprocess-local/eikonal.harness.subprocess.subprocess-local.asd` | — | local-subprocess-runtime |
| `eikonal.harness.telemetry.otel` | library | `telemetry/otel/eikonal.harness.telemetry.otel.asd` | — | — |
| `eikonal.harness.terminal.terminal` | service | `terminal/terminal/eikonal.harness.terminal.terminal.asd` | — | terminal-session-service |
| `eikonal.harness.terminal.terminal-bash` | plugin | `terminal/terminal-bash/eikonal.harness.terminal.terminal-bash.asd` | terminal-bash | — |
| `eikonal.harness.test-support.agent-loop-testkit` | library | `test-support/agent-loop-testkit/eikonal.harness.test-support.agent-loop-testkit.asd` | — | — |
| `eikonal.harness.todo.tool-todo` | plugin | `todo/tool-todo/eikonal.harness.todo.tool-todo.asd` | tool-todo | — |
| `eikonal.harness.util.atomic-write` | library | `util/atomic-write/eikonal.harness.util.atomic-write.asd` | — | — |
| `eikonal.harness.util.buffer` | library | `util/buffer/eikonal.harness.util.buffer.asd` | — | — |
| `eikonal.harness.util.chunked-list` | library | `util/chunked-list/eikonal.harness.util.chunked-list.asd` | — | — |
| `eikonal.harness.util.closed-set` | library | `util/closed-set/eikonal.harness.util.closed-set.asd` | — | — |
| `eikonal.harness.util.code-language` | library | `util/code-language/eikonal.harness.util.code-language.asd` | — | — |
| `eikonal.harness.util.crypto` | library | `util/crypto/eikonal.harness.util.crypto.asd` | — | — |
| `eikonal.harness.util.deque` | library | `util/deque/eikonal.harness.util.deque.asd` | — | — |
| `eikonal.harness.util.home-paths` | library | `util/home-paths/eikonal.harness.util.home-paths.asd` | — | — |
| `eikonal.harness.util.http` | library | `util/http/eikonal.harness.util.http.asd` | — | — |
| `eikonal.harness.util.json` | library | `util/json/eikonal.harness.util.json.asd` | — | — |
| `eikonal.harness.util.launch-environment` | library | `util/launch-environment/eikonal.harness.util.launch-environment.asd` | — | — |
| `eikonal.harness.util.lazy-require` | library | `util/lazy-require/eikonal.harness.util.lazy-require.asd` | — | — |
| `eikonal.harness.util.official-bundles` | library | `util/official-bundles/eikonal.harness.util.official-bundles.asd` | — | — |
| `eikonal.harness.util.output-retention` | library | `util/output-retention/eikonal.harness.util.output-retention.asd` | — | — |
| `eikonal.harness.util.plugin-detail` | library | `util/plugin-detail/eikonal.harness.util.plugin-detail.asd` | — | — |
| `eikonal.harness.util.plugin-market-index` | library | `util/plugin-market-index/eikonal.harness.util.plugin-market-index.asd` | — | — |
| `eikonal.harness.util.test-support` | library | `util/test-support/eikonal.harness.util.test-support.asd` | — | — |
| `eikonal.harness.util.threads` | library | `util/threads/eikonal.harness.util.threads.asd` | — | — |
| `eikonal.harness.util.time` | library | `util/time/eikonal.harness.util.time.asd` | — | — |
| `eikonal.harness.util.timeout` | library | `util/timeout/eikonal.harness.util.timeout.asd` | — | — |
| `eikonal.harness.util.values` | library | `util/values/eikonal.harness.util.values.asd` | — | — |
| `eikonal.harness.util.workspace-path` | library | `util/workspace-path/eikonal.harness.util.workspace-path.asd` | — | — |
| `eikonal.harness.web.tool-web` | plugin | `web/tool-web/eikonal.harness.web.tool-web.asd` | tool-web | — |
| `eikonal.harness.web.web` | service | `web/web/eikonal.harness.web.web.asd` | — | web-runtime |
| `eikonal.harness.web.web-fetch-http` | plugin | `web/web-fetch-http/eikonal.harness.web.web-fetch-http.asd` | web-fetch-http | — |
| `eikonal.harness.web.web-search-deepseek` | plugin | `web/web-search-deepseek/eikonal.harness.web.web-search-deepseek.asd` | web-search-deepseek | — |
| `eikonal.harness.web.web-search-exa` | plugin | `web/web-search-exa/eikonal.harness.web.web-search-exa.asd` | web-search-exa | — |
| `eikonal.harness.web.web-search-perplexity` | plugin | `web/web-search-perplexity/eikonal.harness.web.web-search-perplexity.asd` | web-search-perplexity | — |
| `eikonal.harness.workflow.tool-workflow` | plugin | `workflow/tool-workflow/eikonal.harness.workflow.tool-workflow.asd` | tool-workflow | — |
| `eikonal.harness.workflow.workflow` | library | `workflow/workflow/eikonal.harness.workflow.workflow.asd` | — | — |
| `eikonal.harness.workflow.workflow-ptc` | service | `workflow/workflow-ptc/eikonal.harness.workflow.workflow-ptc.asd` | — | workflow-ptc |
| `eikonal.harness.workspace.workspace` | library | `workspace/workspace/eikonal.harness.workspace.workspace.asd` | — | — |
| `schemastery` | library | `schemastery/schemastery.asd` | — | — |

## 说明

- `plugin`：生产源码至少有一个 `defplugin`；`service`：只有 `defservice`；
  两者都没有的是 `library`。
- 目录下的 `tests/` 不参与分类；`/tests` system 单独计数。
- 这个清单是切片 5 V0 的输入，不是 `defplugin` 重写的完成证明；
  依赖顺序、scope 归属和热替换规则留给 V1。
