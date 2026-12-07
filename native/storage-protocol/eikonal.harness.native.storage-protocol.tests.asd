(defsystem "eikonal.harness.native.storage-protocol.tests"
  :description "FiveAM suite for the native storage hub protocol"
  :depends-on ("eikonal.harness.native.storage"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.storage-protocol/tests
                          '#:run-tests)))
