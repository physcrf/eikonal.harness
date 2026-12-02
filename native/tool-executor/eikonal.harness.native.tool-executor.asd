(defsystem "eikonal.harness.native.tool-executor"
  :description "Native execution selection as a native service"
  :long-description
  "P3 migration of core/tool-executor-native.  The row's whole job is stating that
the deployment runs native function calling; the service states it in ACTIVATE and
withdraws it in DEACTIVATE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.native.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-executor/tests"))))

(defsystem "eikonal.harness.native.tool-executor/tests"
  :description "FiveAM suite for the native executor service"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-executor/tests '#:run-tests)))
