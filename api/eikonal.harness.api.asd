(defsystem "eikonal.harness.api"
  :description "The single embedding API for hosts (RH1.2): seven entry points"
  :long-description
  "The narrow surface an in-image host (the editor's chat panel, a notebook cell)
uses instead of reaching into native.* systems. This first slice delegates the
entries that already have a clear owner: open-session/run-turn (boot.turn),
on-event (native.host), checkpoint (native.session), register-tool (native.tools),
approve (native.user-approval) and define-context-provider
(native.context-provider). GUI migration and system merges land separately."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.boot.turn"
               "eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.goal"
               "eikonal.harness.native.permission-presets"
               "eikonal.harness.native.plan-mode"
               "eikonal.harness.native.user-questions"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.llm-deepseek"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.subagent"
               "eikonal.harness.native.token-meter"
               "eikonal.harness.native.tool-subagent"
               "eikonal.harness.native.workflow"
               "eikonal.harness.native.subagent-spawn-in-process"
               "eikonal.harness.native.subagent-fork-in-process"
               "eikonal.harness.native.tool-subagent-control"
               "eikonal.harness.native.workflow-ptc"
               "eikonal.harness.native.tool-workflow")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "context-package")
                             (:file "context-index")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.api/tests"))))

(defsystem "eikonal.harness.api/tests"
  :description "FiveAM tests for the embedding API surface"
  :depends-on ("eikonal.harness.api"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support.session-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "context-package")
                             (:file "context-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.api/tests '#:run-tests)))
