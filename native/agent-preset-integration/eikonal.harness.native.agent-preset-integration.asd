(defsystem "eikonal.harness.native.agent-preset-integration"
  :description "The declarative agent-preset row and the subagent composition seam as native code"
  :long-description
  "P3 migration of preset/agent-preset-integration and preset/agent-preset,
folded into one native system because they serve one capability: a preset
declaration is registered with the registry, and the registry answers the
subagent runtime's composition seam.

The row's configuration schema and validation, the definition registration, and
the three seam operations are unchanged.  The `cordis:defplugin-class
agent-preset-plugin' tail becomes AGENT-PRESET-INTEGRATION-SERVICE, a plain
DEFINE-SERVICE class: the registry, the registration context, and the row's
configuration are constructor arguments, so no body resolves a service through
`cordis:context-get'.  ACTIVATE validates the configuration, registers the
definition, and keeps the idempotent unregister; DEACTIVATE runs every disposer
in reverse.

The source's two methods per generic (one on the imported registry class and one
on the same class through the legacy package, the transitional hand-off) collapse
to one native method.  No `cordis:service' is inherited: the row provides nothing
back to the tree.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.agent-preset-registry")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.agent-preset-integration/tests"))))

(defsystem "eikonal.harness.native.agent-preset-integration/tests"
  :description "FiveAM suite for the native agent-preset row and composition seam"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.agent-preset-integration"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.compat"
               "eikonal.harness.core.scope"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.agent-preset-integration/tests
                          '#:run-tests)))
