(defsystem "eikonal.harness.boot.standard-driver"
  :description "Common Lisp port of the standard profile's host and agent composition"
  :long-description
  "Port of the composition the `standard' agent preset names: the shared core
bundle (`packages/bundle/base/cordis.patch.yml') plus the preset's own agent face
(`packages/preset/agent-presets/presets/standard/agent.cordis.yml'), reduced to
the profile this port implements — no delegation, no workflow, no web UI.

The two upstream faces are YAML overlays naming npm packages whose `disabled'
members are JavaScript expressions.  This driver builds the same composition as
Lisp data, writes it to a file, and mounts it through EIKONAL.HARNESS.NATIVE.HOST,
so every row is resolved by the port's own hosted-service rules; the dependency
list below is therefore the port's counterpart of the bundle's package.json,
naming every system whose service a row mounts.  The host face is the base tree as the mode bundle
leaves it: `bundle/web-app' disables exactly the per-session rows the agent face
re-mounts, and mounting both faces whole would provide those services twice.  See
log.md §4.7 for the row mapping and src/tree.lisp for the rule.

Unlike the minimal driver, this one owns no transport.  Its deliverable is the
composition: MAIN mounts the tree, reports every row that did not activate, and
stops."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               ;; The native host is the container this tree mounts into: the
               ;; deployment creates the root, mounts the written tree, audits it,
               ;; and disposes the result.  The bridge diverts the Cordis context
               ;; operations the native services still import, until the service
               ;; imports move to the host.
               "eikonal.harness.native.host"
               "eikonal.harness.native.cordis-bridge"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.home-paths"
               ;; the host face's systems
               "eikonal.harness.native.llm"
               "eikonal.harness.native.skill"
               "eikonal.harness.native.goal"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.agent-preset-integration"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.timer"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.plan-mode"
               "eikonal.harness.native.permission-presets"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.agent-default-model"
               "eikonal.harness.native.token-meter"
               "eikonal.harness.native.ptc-runtime"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.llm-retry"
               "eikonal.harness.native.deepseek-llm-api-extensions"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.storage"
               "eikonal.harness.native.storage-json"
               "eikonal.harness.native.storage-domain"
               "eikonal.harness.native.skill-filesystem"
               "eikonal.harness.native.mcp-resources"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-local"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.permission-presets"
               "eikonal.harness.native.shell-env"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs-local"
               "eikonal.harness.native.bash-sandbox"
               "eikonal.harness.native.tool-workflow"
               "eikonal.harness.native.workflow"
               "eikonal.harness.native.workflow-ptc"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.credentials"
               "eikonal.harness.native.credentials-local"
               "eikonal.harness.native.attachment"
               "eikonal.harness.native.attachment-local"
               "eikonal.harness.native.session-log-deepseek"
               "eikonal.harness.native.session-title"
               "eikonal.harness.native.session-title-first-prompt-llm"
               "eikonal.harness.native.user-questions"
               "eikonal.harness.native.session-projection-cache"
               "eikonal.harness.native.fs-observation"
               "eikonal.harness.native.fs-sandbox"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.native.tool-working-directory"
               "eikonal.harness.native.commands"
               "eikonal.harness.native.command-feedback"
               "eikonal.harness.native.goal-round-driver"
               "eikonal.harness.native.spill"
               "eikonal.harness.native.spill-policy"
               "eikonal.harness.native.compaction-image-offload"
               "eikonal.harness.native.checkpoint-policy"
               "eikonal.harness.native.spill-local"
               "eikonal.harness.native.timeout-policy"
               "eikonal.harness.native.repeat-tool-reminder"
               "eikonal.harness.native.web"
               "eikonal.harness.native.web-search-deepseek"
               "eikonal.harness.native.web-fetch-http"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.llm-deepseek"
               ;; The HTTP transport seam the llm-deepseek row names (see TREE.LISP).
               "eikonal.harness.util.http"
               ;; the preset registry row
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.agent-preset-integration"
               ;; The standard face is one agent-preset row, so the plugin that
               ;; reads it must be registered in the loader's table.
               ;; the agent face's systems
               "eikonal.harness.native.persona"
               "eikonal.harness.native.agent-instructions"
               "eikonal.harness.native.tool-bash"
               "eikonal.harness.native.subagent-spawn-in-process"
               "eikonal.harness.native.subagent-fork-in-process"
               ;; Eikonal mounts these two through EXTRA-ROWS; the hosted rules
               ;; that construct them live in this driver, so their classes must
               ;; be defined when the tree is configured.
               "eikonal.harness.native.tool-subagent"
               "eikonal.harness.native.tool-subagent-control"
               "eikonal.harness.native.tool-fs"
               "eikonal.harness.native.tool-fs-search"
               "eikonal.harness.native.tool-jobs"
               "eikonal.harness.native.skill-filesystem"
               "eikonal.harness.native.tool-skill"
               "eikonal.harness.native.command-goal"
               "eikonal.harness.native.tool-goal"
               "eikonal.harness.native.compaction-basic"
               "eikonal.harness.native.command-compact"
               "eikonal.harness.native.compaction-tool-result-pruner"
               "eikonal.harness.native.compaction-image-offload"
               "eikonal.harness.native.tool-ask-user"
               "eikonal.harness.native.tool-todo"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tool-web"
               "eikonal.harness.native.tool-present")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "plan-section")
                             (:file "tree")
                             (:file "deployment")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.standard-driver/tests"))))

(defsystem "eikonal.harness.boot.standard-driver/tests"
  :description "FiveAM test suite for the standard driver Common Lisp port"
  :depends-on ("eikonal.harness.boot.standard-driver" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tree"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.standard-driver/tests '#:run-tests)))
