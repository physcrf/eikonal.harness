(defsystem "eikonal.harness.native.storage"
  :description "The storage hub as a native service"
  :long-description
  "P3's first service row.  The hub keeps its two pieces of state and its four
generic methods; it is a plain CLOS class outside the framework, registered under
the consumer-visible `storage' symbol by the adapter's provide mapping."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.native.storage-protocol"
               "eikonal.harness.storage.storage")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.storage/tests"))))

(defsystem "eikonal.harness.native.storage/tests"
  :description "FiveAM suite for the native storage hub"
  :depends-on ("eikonal.harness.native.storage"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.storage/tests '#:run-tests)))
