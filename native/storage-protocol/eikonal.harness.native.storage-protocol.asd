(defsystem "eikonal.harness.native.storage-protocol"
  :description "The storage hub protocol as a native system"
  :long-description
  "The storage hub's backend-facing vocabulary: the named-backend registry, the
KV facet and its units, the unit descriptor and its name predicate, the hub's
form routes, the lifecycle-only service key, and the refusal family.

This is the protocol, not the hub plugin.  The tree mounts the native hub
EIKONAL.HARNESS.NATIVE.STORAGE, which specializes the routes here; the ported
`storage' class is carried because it is the shape the routes were written
against, not because a deployment instantiates it.

The components load in the order PACKAGE, ERRORS, BACKEND, REGISTRY, INDEX."
  :version "0.1.0"
  :license "MIT"
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "backend")
                             (:file "registry")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.storage-protocol/tests"))))

(defsystem "eikonal.harness.native.storage-protocol/tests"
  :description "FiveAM suite for the native storage hub protocol"
  :depends-on ("eikonal.harness.native.storage-protocol"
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
