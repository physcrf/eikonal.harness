(defsystem "eikonal.harness.preset.agent-preset"
  :description "Common Lisp port of the declarative agent-preset plugin"
  :long-description
  "Port of @deepseek-ai/dsh-agent-preset from TypeScript to Common Lisp.

One `agent-preset' row in an ordinary Cordis composition declares a child plugin
list.  The row registers its definition with the `agentPresets' registry, which
activates the composition under a registry-owned scope; the row itself owns no
Agent, and unloading the row unregisters the definition.

The row is a loader entry carrier, so its `plugins' configuration stays literal
(`!!js' expressions belong to the rows that eventually mount, not to this one).
Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "cordis-loader"
               "eikonal.harness.preset.agent-preset-registry")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.preset.agent-preset/tests"))))

(defsystem "eikonal.harness.preset.agent-preset/tests"
  :description "FiveAM test suite for the agent-preset plugin port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.preset.agent-preset"
               "eikonal.harness.preset.agent-preset-registry"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.preset.agent-preset/tests '#:run-tests)))
