(defsystem "eikonal.harness.native.bash-sandbox.tests"
  :description "FiveAM suite for the native sandbox-consuming bash executor"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.shell"

               "eikonal.harness.native.service"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "helpers")
                             (:file "executor"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.bash-sandbox/tests '#:run-tests)))
