(defsystem "eikonal.harness.native.agent-default-model"
  :description "The default agent model selection as a native service"
  :long-description
  "P3 migration of core/agent-default-model.  The composition entry, the live
settings section layered over it, the wholesale save, and the fallback when the
provider detaches are unchanged; the registration context, the optional settings
provider, and the row's composition entry are constructor arguments instead of
context lookups, and the plugin tail becomes a native service whose ACTIVATE
validates the entry, installs the settings section on an injection fiber, and
keeps every disposer, and whose DEACTIVATE withdraws them in reverse.

The selection the service answers is still the plist
EIKONAL.HARNESS.CORE.AGENT's constructor builds, and the section is still installed
through EIKONAL.HARNESS.NATIVE.SETTINGS' own entry point.

The components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.native.config"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.agent")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.agent-default-model/tests"))))

(defsystem "eikonal.harness.native.agent-default-model/tests"
  :description "FiveAM test suite for the native default agent model selection"
  :depends-on ("eikonal.harness.native.agent-default-model"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.settings"
               "eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "default-model"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.agent-default-model/tests '#:run-tests)))
