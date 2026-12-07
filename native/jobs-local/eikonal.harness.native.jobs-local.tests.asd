(defsystem "eikonal.harness.native.jobs-local.tests"
  :description "FiveAM suite for the native process-local job registry"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs"

               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "jobs"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.jobs-local/tests '#:run-tests)))
