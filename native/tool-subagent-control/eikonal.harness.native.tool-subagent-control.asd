(defsystem "eikonal.harness.native.tool-subagent-control"
  :description "Common Lisp port of the global subagent control tools"
  :long-description
  "Port of @deepseek-ai/dsh-tool-subagent-control from TypeScript to Common Lisp.

The module carries two independently loadable plugins.  The root one registers
the globally named `send_message' and `interrupt_agent' tools — thin model-facing
adapters over the subagent service's send and interrupt operations, which perform
no lifecycle routing of their own.  The `list-agents' half registers the
`list_agents' discovery tool and stays separately mountable, so a deployment can
register continuation delivery without exposing discovery.

One port-local difference is recorded in the file header: the definitions are
values that the plugin registers, rather than a definition built inline at the
registration site, so a test can hold one."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host" "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.subagent")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")
                             (:file "list-agents"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-subagent-control/tests"))))

(defsystem "eikonal.harness.native.tool-subagent-control/tests"
  :description "FiveAM test suite for the subagent control tools port"
  :depends-on ("eikonal.harness.native.tool-subagent-control"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.tools"
               "eikonal.harness.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "control")
                             (:file "list-agents")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-subagent-control/tests '#:run-tests)))
