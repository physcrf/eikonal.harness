(defsystem "eikonal.harness.native.storage-protocol"
  :description "The storage hub protocol as a native system"
  :long-description
  "Protocol re-home of storage/storage.  The storage hub's backend-facing
vocabulary moves here unchanged: the named-backend registry, the KV facet and its
units, the unit descriptor and its name predicate, the hub's form routes, the
lifecycle-only service key, and the refusal family.

This is the protocol, not the hub plugin.  The tree mounts the native hub
EIKONAL.HARNESS.NATIVE.STORAGE, which specializes the routes here; the ported
`storage' class is carried because it is the shape the routes were written
against, not because a deployment instantiates it.  The source system stays in
the tree as the boot driver's anchor until the remaining source consumers move.

The source package is also named here on purpose: BRIDGE.LISP specializes each
spelling on the other's classes, so the source storage-domain suite that mounts
the native hub through the legacy generics keeps dispatching, and a native
consumer handed a legacy backend or registry keeps dispatching too.  The
condition classes subclass their source counterparts, so a source handler catches
a native refusal by class and by code; the reverse does not hold.  The bridge goes
away with the source system.

The components load in the order PACKAGE, ERRORS, BACKEND, REGISTRY, INDEX,
BRIDGE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.storage.storage")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "backend")
                             (:file "registry")
                             (:file "index")
                             (:file "bridge"))))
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
