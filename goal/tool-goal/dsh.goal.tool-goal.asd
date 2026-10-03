(defsystem "dsh.goal.tool-goal"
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
  :depends-on ("cordis"
               "schemastery"
               "dsh.util.json"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.goal.goal"
               "dsh.session.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "authority")
                             (:file "wrapup")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.goal.tool-goal/tests"))))

(defsystem "dsh.goal.tool-goal/tests"
  :description "FiveAM test suite for the model-facing goal tools port"
  :depends-on ("dsh.goal.tool-goal"
               "cordis"
               "dsh.util.json"
               "dsh.util.values"
               "dsh.util.timeout"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.agent-loop"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.goal.goal"
               "dsh.session.session-projection"
               "dsh.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-goal"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.goal.tool-goal/tests '#:run-tests)))