(defsystem "eikonal.harness.native.persona.tests"
  :description "FiveAM suite for the native persona row"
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
                             (:file "persona"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.persona/tests '#:run-tests)))
