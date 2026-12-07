(defsystem "eikonal.harness.native.storage-json.tests"
  :description "FiveAM suite for the native JSON storage backend"
  :depends-on ("eikonal.harness.native.storage"
               "eikonal.harness.native.storage"

               "eikonal.harness.native.storage"
               "eikonal.harness.util.json"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "contract")
                             (:file "json-backend"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.storage-json/tests '#:run-tests)))
