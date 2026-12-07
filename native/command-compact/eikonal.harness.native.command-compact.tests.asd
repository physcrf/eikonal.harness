(defsystem "eikonal.harness.native.command-compact.tests"
  :description "FiveAM suite for the native /compact command"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "command-compact"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.command-compact/tests '#:run-tests)))
