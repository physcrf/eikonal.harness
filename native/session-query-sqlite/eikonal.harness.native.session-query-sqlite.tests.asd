(defsystem "eikonal.harness.native.session-query-sqlite.tests"
  :description "FiveAM suite for the native SQLite index query rules"
  :depends-on ("eikonal.harness.native.storage"
               "fiveam"
               "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "where")
                             (:file "snippet"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-query-sqlite/tests
                          '#:run-tests)))
