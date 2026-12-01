(defsystem "eikonal.harness.goal.tool-goal"
  :description "Common Lisp port of the harness model-facing goal tools"
  :long-description
  "Port of @deepseek-ai/dsh-tool-goal from TypeScript to Common Lisp.

The model-facing `get_goal', `create_goal', and `update_goal' tools over the
persisted same-session goal domain, plus the `tool:goal' policy section that
carries their guidance.  Every state-changing call is authenticated against the
live agent registry, the driver's initiator boundary, and the open turn's event
cut, so a goal cannot be created or completed by anything but a direct human
turn or the exact admitted goal round.

The components load in the order PACKAGE, ERRORS, AUTHORITY, WRAPUP, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.goal.goal"
               "eikonal.harness.session.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "authority")
                             (:file "wrapup")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.goal.tool-goal/tests"))))

(defsystem "eikonal.harness.goal.tool-goal/tests"
  :description "FiveAM test suite for the model-facing goal tools port"
  :depends-on ("eikonal.harness.native.tool-executor"
               "eikonal.harness.native.compat" "eikonal.harness.util.test-support"
               "eikonal.harness.goal.tool-goal"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.goal.goal"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-goal"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.goal.tool-goal/tests '#:run-tests)))
