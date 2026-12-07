(defsystem "eikonal.harness.native.fs-sandbox.tests"
  :description "FiveAM suite for the native sandbox-enforcing filesystem backend"
  :depends-on ("eikonal.harness.native.fs"
               "eikonal.harness.native.fs"

               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs-sandbox/tests '#:run-tests)))
