(defsystem "eikonal.harness.native.checkpoint-policy.tests"
  :description "FiveAM suite for the native checkpoint policy"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support" "eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.checkpoint-policy/tests '#:run-tests)))
