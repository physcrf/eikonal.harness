(defsystem "eikonal.harness.preset.agent-preset-integration"
  :description "Common Lisp port of the agent-preset registry's subagent composition seam"
  :long-description
  "The subagent runtime reads a session's agent preset through two generic
functions (EIKONAL.HARNESS.SUBAGENT.SUBAGENT:AGENT-PRESETS-COMPOSED-PRESET and
...COMPOSE-FROM), so a deployment may supply a roster without the runtime
depending on it.  This system specializes both on the ported registry.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.preset.agent-preset-registry"
               "eikonal.harness.subagent.subagent")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.preset.agent-preset-integration/tests"))))

(defsystem "eikonal.harness.preset.agent-preset-integration/tests"
  :description "FiveAM test suite for the agent-preset composition seam"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.preset.agent-preset-integration"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.preset.agent-preset-registry"
               "eikonal.harness.core.scope"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.preset.agent-preset-integration/tests '#:run-tests)))
