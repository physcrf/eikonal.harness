(defsystem "eikonal.harness.native.tool-goal.tests"
  :description "FiveAM suite for the native goal tools"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-goal"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-goal/tests '#:run-tests)))
