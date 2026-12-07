(defsystem "eikonal.harness.native.jobs.tests"
  :description "FiveAM suite for the native background-job registry seam"
  :depends-on ("eikonal.harness.native.jobs"
               "eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "cosmokit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service")
                             (:file "events"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.jobs/tests '#:run-tests)))
