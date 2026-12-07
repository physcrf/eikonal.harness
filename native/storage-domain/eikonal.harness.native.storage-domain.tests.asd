(defsystem "eikonal.harness.native.storage-domain.tests"
  :description "FiveAM test suite for the native storage domain"
  :depends-on ("eikonal.harness.native.storage"

               "eikonal.harness.native.storage"
               "eikonal.harness.native.storage"
               "eikonal.harness.native.storage"
               "eikonal.harness.util.json"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.config"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "memory-backend")
                             (:file "domain"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.storage-domain/tests '#:run-tests)))
