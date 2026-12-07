(defsystem "eikonal.harness.native.spill-policy.tests"
  :description "FiveAM test suite for the native spill policy service"
  :depends-on ("eikonal.harness.native.spill"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.spill"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "notice")
                             (:file "retention")
                             (:file "index"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.spill-policy/tests '#:run-tests)))
