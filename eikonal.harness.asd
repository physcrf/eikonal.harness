;;;; eikonal.harness.asd --- the checkout behind one name: every system, and no components
;;;;
;;;; This checkout defines one system per ported package, each with its own .asd
;;;; beside its sources, and this file is the umbrella over them: a dependency
;;;; list, with no sources of its own.
;;;; A caller loads a system by naming it, so a caller that wants the whole port
;;;; — a REPL session, a downstream host, a script — would otherwise list the
;;;; systems under `cordis/', `util/', `llm/', `boot/', `spill/', `identity/',
;;;; `credentials/', `settings/', `storage/', `fs/', `core/', `goal/', `compaction/',
;;;; `feedback/', `session/', `ptc-runtime/', `sandbox/', `interaction/', `subprocess/',
;;;; `terminal/', `shell/', `jobs/', `preset/', `context/', `attachment/',
;;;; `plan/', `skill/', `subagent/', `mcp/', and `test-support/'.  This file is the one name for that set: `(ql:quickload "eikonal.harness")'
;;;; resolves and compiles every system the checkout defines, and defines no
;;;; source file of its own.
;;;;
;;;; It is an umbrella, not a primary definition.  Every system named below keeps
;;;; its own .asd beside its sources — its dependencies, its components, its
;;;; version, its license, and its FiveAM suite — and this file repeats only the
;;;; names.  Nothing here adds an edge the real definition does not already
;;;; declare, so the two cannot drift into a different build.
;;;;
;;;; The systems are listed the way log.md's coverage table groups them: the
;;;; vendor frameworks first, then the packages in upstream's own layout.  The
;;;; grouping is commentary; ASDF resolves the graph from the individual .asd
;;;; files and the order here carries no meaning.
;;;;
;;;; Differently from a leaf system:
;;;;
;;;;   No components and no version of its own
;;;;     This file compiles nothing.  It is a dependency list, and every system
;;;;     in it keeps its own version and license with its sources.
;;;;
;;;;   The suites are not pulled in
;;;;     Every FiveAM suite is a `.../tests' system of its own, so loading this
;;;;     one compiles the 122 systems and starts no test.  Run a suite with
;;;;     `asdf:test-system', or load the `.../tests' system, to test one system.

(defsystem "eikonal.harness"
  :description "The DeepSeek Harness core port: every system in this checkout, under one name"
  :long-description
  "Umbrella system over the systems of the Common Lisp port of the DeepSeek
Harness core.  It has no components and no source files: loading it resolves and
compiles the systems this checkout defines, in the dependency order their own
.asd files state.

It exists so a caller can name the checkout once.  Each system still keeps its
own definition beside its sources, and this file repeats only their names."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               ;; the vendor frameworks the loader and every plugin build on
               "cordis" "cordis-loader" "cordis-include" "cordis-timer"
               "cordis-logger-console" "cosmokit" "schemastery"
               ;; packages/util, plus this port's own json and http
               "eikonal.harness.util.atomic-write" "eikonal.harness.util.values" "eikonal.harness.util.crypto"
               "eikonal.harness.util.code-language"
               "eikonal.harness.util.timeout" "eikonal.harness.util.home-paths"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.launch-environment" "eikonal.harness.util.chunked-list"
               "eikonal.harness.util.deque" "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.output-retention" "eikonal.harness.util.json"
               "eikonal.harness.util.buffer"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.closed-set" "eikonal.harness.util.http"
               ;; packages/llm
               "eikonal.harness.llm.llm" "eikonal.harness.llm.llm-retry"
               "eikonal.harness.llm.deepseek-llm-api-extensions" "eikonal.harness.llm.llm-deepseek"
               "eikonal.harness.llm.llm-deepseek-api-key"
               "eikonal.harness.llm.llm-deepseek-account"
               "eikonal.harness.llm.token-meter"
               ;; packages/boot
               "eikonal.harness.api.job-controller"
               "eikonal.harness.api.account-controller"
               "eikonal.harness.api.remote-access"
               "eikonal.harness.telemetry.otel"
               "eikonal.harness.ssh.ssh-helper-runtime"
               "eikonal.harness.boot.app-boot" "eikonal.harness.boot.cmdline" "eikonal.harness.boot.plugin-manager"
               "eikonal.harness.boot.minimal-driver"
               "eikonal.harness.boot.standard-driver"
               ;; packages/spill
               "eikonal.harness.spill.spill" "eikonal.harness.spill.spill-policy" "eikonal.harness.spill.spill-local"
               ;; packages/identity, credentials, settings, storage
               "eikonal.harness.identity.anonymous-user-id" "eikonal.harness.credentials.credentials"
               "eikonal.harness.credentials.deepseek-account"
               "eikonal.harness.credentials.deepseek-account-platform"
               "eikonal.harness.credentials.credentials-local"
               "eikonal.harness.settings.settings"
               "eikonal.harness.storage.storage" "eikonal.harness.storage.storage-json"
               "eikonal.harness.storage.storage-domain"
               ;; packages/fs
               "eikonal.harness.fs.fs" "eikonal.harness.fs.fs-local" "eikonal.harness.fs.fs-observation-policy"
               "eikonal.harness.fs.fs-sandbox"
               ;; packages/core
               "eikonal.harness.core.scope" "eikonal.harness.core.session" "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.agent" "eikonal.harness.core.agent-loop"
               "eikonal.harness.core.agent-tool-presentation" "eikonal.harness.core.agent-default-model"
               "eikonal.harness.core.tools"
               ;; packages/goal
               "eikonal.harness.goal.goal" "eikonal.harness.goal.tool-goal" "eikonal.harness.goal.command-goal"
               "eikonal.harness.goal.goal-round-driver"
               ;; packages/compaction
               "eikonal.harness.compaction.compaction"
               "eikonal.harness.compaction.compaction-basic"
               "eikonal.harness.compaction.compaction-image-offload"
               "eikonal.harness.compaction.compaction-tool-result-pruner"
               "eikonal.harness.compaction.command-compact"
               ;; packages/feedback
               "eikonal.harness.feedback.command-feedback"
               ;; packages/session
               "eikonal.harness.session.session-projection"
               "eikonal.harness.session.session-projection-cache" "eikonal.harness.session.session-format"
               "eikonal.harness.session.session-format-v0-to-v1"
               "eikonal.harness.session.session-format-v1-to-v2"
               "eikonal.harness.session.session-format-v2-to-v3"
               "eikonal.harness.session.session-format-v3-to-v4"
               "eikonal.harness.session.session-format-catalog"
               "eikonal.harness.session.session-persistence"
               "eikonal.harness.session.session-persistence-jsonl"
               "eikonal.harness.session.session-checkpoint-policy"
               "eikonal.harness.session.session-log-deepseek"
               "eikonal.harness.session.session-title"
               "eikonal.harness.session.session-title-llm"
               "eikonal.harness.session.session-title-first-prompt-llm"
               "eikonal.harness.preset.agent-preset-registry"
               "eikonal.harness.preset.agent-preset"
               "eikonal.harness.preset.agent-preset-integration"
               "eikonal.harness.session.working-directory"
               "eikonal.harness.session.tool-working-directory"
               ;; packages/ptc-runtime, sandbox, interaction
               "eikonal.harness.ptc-runtime.ptc-runtime" "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy" "eikonal.harness.sandbox.local"
               "eikonal.harness.interaction.user-approval"
               "eikonal.harness.interaction.commands" "eikonal.harness.interaction.user-questions"
               "eikonal.harness.interaction.tool-ask-user"
               "eikonal.harness.interaction.permission-presets"
               ;; packages/subprocess, terminal, shell
               "eikonal.harness.shell.shell" "eikonal.harness.shell.shell-env"
               "eikonal.harness.shell.bash-local" "eikonal.harness.shell.bash-sandbox"
               "eikonal.harness.shell.tool-bash"
               "eikonal.harness.jobs.jobs" "eikonal.harness.jobs.jobs-local" "eikonal.harness.jobs.tool-jobs"
               "eikonal.harness.preset.persona"
               "eikonal.harness.fs.tool-str-replace-editor"
               "eikonal.harness.context.agent-instructions"
               "eikonal.harness.context.time-context"
               "eikonal.harness.schedule.schedule"
               "eikonal.harness.schedule.tool-schedule"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.util.lazy-require"
               "eikonal.harness.attachment.attachment" "eikonal.harness.attachment.attachment-local"
               "eikonal.harness.fs.tool-fs-search"
               "eikonal.harness.fs.tool-fs"
               ;; packages/plan
               "eikonal.harness.plan.plan-mode"
               ;; packages/subagent
               "eikonal.harness.subagent.subagent"
               "eikonal.harness.subagent.subagent-spawn-in-process"
               "eikonal.harness.subagent.subagent-spawn-in-process/tests"
               "eikonal.harness.subagent.subagent-fork-in-process"
               "eikonal.harness.subagent.subagent-fork-in-process/tests"
               "eikonal.harness.subagent.tool-subagent-control"
               "eikonal.harness.subagent.tool-subagent-control/tests"
               "eikonal.harness.subagent.tool-subagent"
               "eikonal.harness.subagent.tool-subagent/tests"
               "eikonal.harness.subagent.subagent-codex"
               "eikonal.harness.subagent.subagent-codex/tests"
               "eikonal.harness.subagent.subagent-acp"
               "eikonal.harness.subagent.subagent-acp/tests"
               ;; packages/sdk
               "eikonal.harness.sdk.protocol"
               "eikonal.harness.sdk.protocol/tests"
               "eikonal.harness.subprocess.subprocess" "eikonal.harness.subprocess.subprocess-local"
               "eikonal.harness.terminal.terminal" "eikonal.harness.terminal.terminal-bash"
               "eikonal.harness.shell.tool-bash-persistent"
               ;; packages/skill
               "eikonal.harness.skill.skill" "eikonal.harness.skill.tool-skill"
               "eikonal.harness.skill.skill-filesystem"
               "eikonal.harness.skill.skill-badge"
               ;; packages/web
               "eikonal.harness.web.web" "eikonal.harness.web.web-search-deepseek"
               "eikonal.harness.web.web-fetch-http" "eikonal.harness.web.tool-web"
               ;; packages/todo, packages/deliverables
               "eikonal.harness.todo.tool-todo"
               "eikonal.harness.deliverables.tool-present"
               ;; packages/guard
               "eikonal.harness.guard.timeout-policy"
               "eikonal.harness.guard.repeat-tool-reminder"
               ;; packages/mcp
               "eikonal.harness.mcp.mcp-resources"
               ;; the Ralph tool's handoff rules
               "eikonal.harness.experimental.tool-ralph"
               "eikonal.harness.experimental.browser-use-runtime"
               "eikonal.harness.computer-use.computer-use"
               "eikonal.harness.experimental.client-ui-cot-translation"
               "eikonal.harness.experimental.agent-team"
               "eikonal.harness.experimental.speech-to-text"
               "eikonal.harness.extensions.tool-cordis"
               "eikonal.harness.apps.cli"
               "eikonal.harness.boot.hmr"
               "eikonal.harness.session-query.session-query"
               "eikonal.harness.session.session-log-export"
               "eikonal.harness.workspace.workspace"
               "eikonal.harness.deliverables.workspace-changes"
               "eikonal.harness.host.open-in-app"
               "eikonal.harness.experimental.tool-session-query"
               "eikonal.harness.mcp.mcp-client"
               "eikonal.harness.lsp.lsp"
               "eikonal.harness.lsp.lsp-stdio"
               "eikonal.harness.workflow.workflow-ptc"
               "eikonal.harness.workflow.workflow"
               "eikonal.harness.ptc-runtime.ptc-runtime-node"
               "eikonal.harness.workflow.tool-workflow"
               "eikonal.harness.experimental.ptc-runtime-python"
               "eikonal.harness.ssh.ssh"
               "eikonal.harness.session-query.session-query-sqlite"
               "eikonal.harness.acp.acp"
               "eikonal.harness.ssh.fs-ssh"
               "eikonal.harness.lsp.tool-lsp"
               "eikonal.harness.storage.storage-sqlite"
               "eikonal.harness.ssh.subprocess-ssh"))
