(defsystem "eikonal.harness.native.fs-local.tests"
  :description "FiveAM test suite for the native host-filesystem backend"
  :depends-on ("eikonal.harness.native.fs"
               "eikonal.harness.native.fs"

               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "fsio")
                             (:file "filesystem"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs-local/tests '#:run-tests)))
