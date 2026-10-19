;;;; dsh.asd --- the checkout behind one name: every system, and no components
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
;;;; `plan/', `skill/', `subagent/', `mcp/', and `test-support/'.  This file is the one name for that set: `(ql:quickload "dsh")'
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

(defsystem "dsh"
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
               "dsh.util.atomic-write" "dsh.util.values" "dsh.util.crypto"
               "dsh.util.code-language"
               "dsh.util.timeout" "dsh.util.home-paths"
               "dsh.util.launch-environment" "dsh.util.chunked-list"
               "dsh.util.deque" "dsh.util.workspace-path"
               "dsh.util.output-retention" "dsh.util.json"
               "dsh.util.buffer"
               "dsh.util.test-support"
               "dsh.util.closed-set" "dsh.util.http"
               ;; packages/llm
               "dsh.llm.llm" "dsh.llm.llm-retry"
               "dsh.llm.deepseek-llm-api-extensions" "dsh.llm.llm-deepseek"
               "dsh.llm.llm-deepseek-api-key"
               "dsh.llm.llm-deepseek-account"
               "dsh.llm.token-meter"
               ;; packages/boot
               "dsh.api.job-controller"
               "dsh.api.account-controller"
               "dsh.api.remote-access"
               "dsh.telemetry.otel"
               "dsh.ssh.ssh-helper-runtime"
               "dsh.boot.app-boot" "dsh.boot.cmdline" "dsh.boot.plugin-manager"
               "dsh.boot.minimal-driver"
               "dsh.boot.standard-driver"
               ;; packages/spill
               "dsh.spill.spill" "dsh.spill.spill-policy" "dsh.spill.spill-local"
               ;; packages/identity, credentials, settings, storage
               "dsh.identity.anonymous-user-id" "dsh.credentials.credentials"
               "dsh.credentials.deepseek-account"
               "dsh.credentials.deepseek-account-platform"
               "dsh.credentials.credentials-local"
               "dsh.settings.settings"
               "dsh.storage.storage" "dsh.storage.storage-json"
               "dsh.storage.storage-domain"
               ;; packages/fs
               "dsh.fs.fs" "dsh.fs.fs-local" "dsh.fs.fs-observation-policy"
               "dsh.fs.fs-sandbox"
               ;; packages/core
               "dsh.core.scope" "dsh.core.session" "dsh.core.system-prompt"
               "dsh.core.agent" "dsh.core.agent-loop"
               "dsh.core.agent-tool-presentation" "dsh.core.agent-default-model"
               "dsh.core.tools"
               ;; packages/goal
               "dsh.goal.goal" "dsh.goal.tool-goal" "dsh.goal.command-goal"
               "dsh.goal.goal-round-driver"
               ;; packages/compaction
               "dsh.compaction.compaction"
               "dsh.compaction.compaction-basic"
               "dsh.compaction.compaction-image-offload"
               "dsh.compaction.compaction-tool-result-pruner"
               "dsh.compaction.command-compact"
               ;; packages/feedback
               "dsh.feedback.command-feedback"
               ;; packages/session
               "dsh.session.session-projection"
               "dsh.session.session-projection-cache" "dsh.session.session-format"
               "dsh.session.session-format-v0-to-v1"
               "dsh.session.session-format-v1-to-v2"
               "dsh.session.session-format-v2-to-v3"
               "dsh.session.session-format-v3-to-v4"
               "dsh.session.session-format-catalog"
               "dsh.session.session-persistence"
               "dsh.session.session-persistence-jsonl"
               "dsh.session.session-checkpoint-policy"
               "dsh.session.session-log-deepseek"
               "dsh.session.session-title"
               "dsh.session.session-title-llm"
               "dsh.session.session-title-first-prompt-llm"
               "dsh.preset.agent-preset-registry"
               "dsh.preset.agent-preset"
               "dsh.preset.agent-preset-integration"
               "dsh.session.working-directory"
               "dsh.session.tool-working-directory"
               ;; packages/ptc-runtime, sandbox, interaction
               "dsh.ptc-runtime.ptc-runtime" "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy" "dsh.sandbox.local"
               "dsh.interaction.user-approval"
               "dsh.interaction.commands" "dsh.interaction.user-questions"
               "dsh.interaction.tool-ask-user"
               "dsh.interaction.permission-presets"
               ;; packages/subprocess, terminal, shell
               "dsh.shell.shell" "dsh.shell.shell-env"
               "dsh.shell.bash-local" "dsh.shell.bash-sandbox"
               "dsh.shell.tool-bash"
               "dsh.jobs.jobs" "dsh.jobs.jobs-local" "dsh.jobs.tool-jobs"
               "dsh.preset.persona"
               "dsh.fs.tool-str-replace-editor"
               "dsh.context.agent-instructions"
               "dsh.context.time-context"
               "dsh.schedule.schedule"
               "dsh.schedule.tool-schedule"
               "dsh.test-support.agent-loop-testkit"
               "dsh.util.lazy-require"
               "dsh.attachment.attachment" "dsh.attachment.attachment-local"
               "dsh.fs.tool-fs-search"
               "dsh.fs.tool-fs"
               ;; packages/plan
               "dsh.plan.plan-mode"
               ;; packages/subagent
               "dsh.subagent.subagent"
               "dsh.subagent.subagent-spawn-in-process"
               "dsh.subagent.subagent-spawn-in-process/tests"
               "dsh.subagent.subagent-fork-in-process"
               "dsh.subagent.subagent-fork-in-process/tests"
               "dsh.subagent.tool-subagent-control"
               "dsh.subagent.tool-subagent-control/tests"
               "dsh.subagent.tool-subagent"
               "dsh.subagent.tool-subagent/tests"
               "dsh.subagent.subagent-codex"
               "dsh.subagent.subagent-codex/tests"
               "dsh.subagent.subagent-acp"
               "dsh.subagent.subagent-acp/tests"
               ;; packages/sdk
               "dsh.sdk.protocol"
               "dsh.sdk.protocol/tests"
               "dsh.subprocess.subprocess" "dsh.subprocess.subprocess-local"
               "dsh.terminal.terminal" "dsh.terminal.terminal-bash"
               "dsh.shell.tool-bash-persistent"
               ;; packages/skill
               "dsh.skill.skill" "dsh.skill.tool-skill"
               "dsh.skill.skill-filesystem"
               "dsh.skill.skill-badge"
               ;; packages/web
               "dsh.web.web" "dsh.web.web-search-deepseek"
               "dsh.web.web-fetch-http" "dsh.web.tool-web"
               ;; packages/todo, packages/deliverables
               "dsh.todo.tool-todo"
               "dsh.deliverables.tool-present"
               ;; packages/guard
               "dsh.guard.timeout-policy"
               "dsh.guard.repeat-tool-reminder"
               ;; packages/mcp
               "dsh.mcp.mcp-resources"
               ;; the Ralph tool's handoff rules
               "dsh.experimental.tool-ralph"
               "dsh.experimental.browser-use-runtime"
               "dsh.computer-use.computer-use"
               "dsh.experimental.client-ui-cot-translation"
               "dsh.experimental.agent-team"
               "dsh.experimental.speech-to-text"
               "dsh.extensions.tool-cordis"
               "dsh.apps.cli"
               "dsh.boot.hmr"
               "dsh.session-query.session-query"
               "dsh.session.session-log-export"
               "dsh.workspace.workspace"
               "dsh.deliverables.workspace-changes"
               "dsh.host.open-in-app"
               "dsh.experimental.tool-session-query"
               "dsh.mcp.mcp-client"
               "dsh.lsp.lsp"
               "dsh.lsp.lsp-stdio"
               "dsh.workflow.workflow-ptc"
               "dsh.workflow.workflow"
               "dsh.ptc-runtime.ptc-runtime-node"
               "dsh.workflow.tool-workflow"
               "dsh.experimental.ptc-runtime-python"
               "dsh.ssh.ssh"
               "dsh.session-query.session-query-sqlite"
               "dsh.acp.acp"
               "dsh.ssh.fs-ssh"
               "dsh.lsp.tool-lsp"
               "dsh.storage.storage-sqlite"
               "dsh.ssh.subprocess-ssh"))
