(defsystem "dsh.boot.standard-driver"
  :description "Common Lisp port of the standard profile's host and agent composition"
  :long-description
  "Port of the composition the `standard' agent preset names: the shared core
bundle (`packages/bundle/base/cordis.patch.yml') plus the preset's own agent face
(`packages/preset/agent-presets/presets/standard/agent.cordis.yml'), reduced to
the profile this port implements — no delegation, no workflow, no web UI.

The two upstream faces are YAML overlays naming npm packages whose `disabled'
members are JavaScript expressions.  This driver builds the same composition as
Lisp data, writes it to a file, and mounts it through DSH.BOOT.APP-BOOT, so every
row is resolved by the port's own plugin registry; the dependency list below is
therefore the port's counterpart of the bundle's package.json, naming every system
whose plugin a row mounts.  The host face is the base tree as the mode bundle
leaves it: `bundle/web-app' disables exactly the per-session rows the agent face
re-mounts, and mounting both faces whole would provide those services twice.  See
log.md §4.7 for the row mapping and src/tree.lisp for the rule.

Unlike the minimal driver, this one owns no transport.  Its deliverable is the
composition: MAIN mounts the tree, reports every row that did not activate, and
stops."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "cordis-loader"
               "cordis-timer"
               "dsh.boot.app-boot"
               "dsh.util.crypto"
               "dsh.util.home-paths"
               ;; the host face's systems
               "dsh.llm.llm"
               "dsh.llm.llm-retry"
               "dsh.llm.deepseek-llm-api-extensions"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.session.session-projection"
               "dsh.storage.storage"
               "dsh.storage.storage-json"
               "dsh.storage.storage-domain"
               "dsh.subprocess.subprocess-local"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.sandbox.local"
               "dsh.shell.bash-sandbox"
               "dsh.interaction.user-approval"
               "dsh.interaction.permission-presets"
               "dsh.shell.shell-env"
               "dsh.settings.settings"
               "dsh.credentials.credentials-local"
               "dsh.session.session-persistence-jsonl"
               "dsh.attachment.attachment-local"
               "dsh.session.session-log-deepseek"
               "dsh.session.session-title"
               "dsh.session.session-title-first-prompt-llm"
               "dsh.interaction.user-questions"
               "dsh.core.agent-default-model"
               "dsh.jobs.jobs-local"
               "dsh.session.session-projection-cache"
               "dsh.fs.fs-observation-policy"
               "dsh.fs.fs-sandbox"
               "dsh.session.working-directory"
               "dsh.session.tool-working-directory"
               "dsh.skill.skill"
               "dsh.interaction.commands"
               "dsh.feedback.command-feedback"
               "dsh.goal.goal"
               "dsh.goal.goal-round-driver"
               "dsh.llm.token-meter"
               "dsh.compaction.compaction-image-offload"
               "dsh.session.session-checkpoint-policy"
               "dsh.spill.spill-local"
               "dsh.guard.timeout-policy"
               "dsh.guard.repeat-tool-reminder"
               "dsh.ptc-runtime.ptc-runtime"
               "dsh.web.web"
               "dsh.web.web-search-deepseek"
               "dsh.web.web-fetch-http"
               "dsh.mcp.mcp-resources"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.llm.llm-deepseek"
               ;; The HTTP transport seam the llm-deepseek row names (see TREE.LISP).
               "dsh.util.http"
               "dsh.core.agent-loop"
               ;; the preset registry row
               "dsh.preset.agent-preset-registry"
               ;; The standard face is one agent-preset row, so the plugin that
               ;; reads it must be registered in the loader's table.
               "dsh.preset.agent-preset"
               ;; the agent face's systems
               "dsh.preset.persona"
               "dsh.context.agent-instructions"
               "dsh.shell.tool-bash"
               "dsh.fs.tool-fs"
               "dsh.fs.tool-fs-search"
               "dsh.jobs.tool-jobs"
               "dsh.skill.skill-filesystem"
               "dsh.skill.tool-skill"
               "dsh.goal.command-goal"
               "dsh.goal.tool-goal"
               "dsh.plan.plan-mode"
               "dsh.compaction.compaction-basic"
               "dsh.compaction.command-compact"
               "dsh.compaction.compaction-tool-result-pruner"
               "dsh.interaction.tool-ask-user"
               "dsh.todo.tool-todo"
               "dsh.web.tool-web"
               "dsh.deliverables.tool-present")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "plan-section")
                             (:file "tree")
                             (:file "deployment")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.boot.standard-driver/tests"))))

(defsystem "dsh.boot.standard-driver/tests"
  :description "FiveAM test suite for the standard driver Common Lisp port"
  :depends-on ("dsh.boot.standard-driver" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tree"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.boot.standard-driver/tests '#:run-tests)))
