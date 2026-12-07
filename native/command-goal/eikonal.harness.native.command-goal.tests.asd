(defsystem "eikonal.harness.native.command-goal.tests"
  :description "FiveAM suite for the native /goal command"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.attachment"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "command-goal"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.command-goal/tests '#:run-tests)))
