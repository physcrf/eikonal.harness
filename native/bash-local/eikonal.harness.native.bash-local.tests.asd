(defsystem "eikonal.harness.native.bash-local.tests"
  :description "FiveAM suite for the native unconfined bash executor"
  :depends-on ("eikonal.harness.native.shell"

               "eikonal.harness.native.service"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "executor")
                             (:file "settings"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.bash-local/tests '#:run-tests)))
