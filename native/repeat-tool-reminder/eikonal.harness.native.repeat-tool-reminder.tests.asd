(defsystem "eikonal.harness.native.repeat-tool-reminder.tests"
  :description "FiveAM suite for the native repeat-call guard"
  :depends-on ("eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.repeat-tool-reminder/tests '#:run-tests)))
