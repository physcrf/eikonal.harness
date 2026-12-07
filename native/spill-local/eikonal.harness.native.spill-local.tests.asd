(defsystem "eikonal.harness.native.spill-local.tests"
  :description "FiveAM suite for the native local spill backend"
  :depends-on ("eikonal.harness.native.spill"

               "eikonal.harness.native.spill"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "store")
                             (:file "cleanup")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.spill-local/tests '#:run-tests)))
