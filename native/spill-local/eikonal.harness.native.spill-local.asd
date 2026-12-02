(defsystem "eikonal.harness.native.spill-local"
  :description "The local filesystem spill backend as a native service"
  :long-description
  "P3 migration of spill/spill-local.  The safe-name encoding, the session-hash
directory, the exclusive owner-only write, the private root, and the best-effort
startup sweep are unchanged; the plugin tail becomes a plain native service whose
configuration and warning sink are constructor arguments, whose ACTIVATE resolves
the configuration, fixes the root, runs the sweep, and stores the disposer stack,
and whose DEACTIVATE runs it in reverse.

The class is NOT a `cordis:service' and NOT a subclass of the seam's abstract
`spill-store' class: it implements the seam's SAVE-TEXT generic directly.  The
store's consumer key (`eikonal.harness.native.spill:+spill-store-service-name+')
is published by the composition — the tree row's `:provide' alist maps this
system's native service name to that exact symbol — so no body resolves a service
through `cordis:context-get'.

The components load in the order PACKAGE, STORE, CLEANUP, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.spill"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.fs-local")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "store")
                             (:file "cleanup")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.spill-local/tests"))))

(defsystem "eikonal.harness.native.spill-local/tests"
  :description "FiveAM suite for the native local spill backend"
  :depends-on ("eikonal.harness.native.spill-local"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.spill"
               "eikonal.harness.native.fs-local"
               "cordis"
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
