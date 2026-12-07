(defsystem "eikonal.harness.native.command-feedback.tests"
  :description "FiveAM test suite for the native session-feedback services"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.commands"

               "eikonal.harness.native.service"
               "eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.commands"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.workspace-path"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.command-feedback/tests '#:run-tests)))
