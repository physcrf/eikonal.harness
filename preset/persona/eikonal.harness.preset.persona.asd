(defsystem "eikonal.harness.preset.persona"
  :description "Common Lisp port of the harness per-agent persona row"
  :long-description
  "Port of @deepseek-ai/dsh-persona from TypeScript to Common Lisp.

A per-agent persona as a composable row.  `dsh-system-prompt' owns the global
persona as its own config and registers that section unconditionally, so this row
is scope-only: mounted inside an agent preset it shadows the deployment persona
for that one session, and mounted globally it collides with the registry's own
registration and fails loud.

The original imports `dsh-system-prompt' only for the two section names and the
registry type; the two names are imported and re-exported here, and the registry
is reached through the `system-prompt' service by its exported name."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "eikonal.harness.core.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.preset.persona/tests"))))

(defsystem "eikonal.harness.preset.persona/tests"
  :description "FiveAM test suite for the persona row port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.preset.persona"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.scope"
               "cordis"
               "schemastery"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "persona"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.preset.persona/tests '#:run-tests)))
