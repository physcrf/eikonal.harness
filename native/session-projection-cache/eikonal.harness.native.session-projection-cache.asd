(defsystem "eikonal.harness.native.session-projection-cache"
  :description "The persisted session-projection cache as a native service"
  :long-description
  "P3 migration of session/session-projection-cache.  The domain declaration, the
record schemas, the write-behind path, the listing read, and the cold-read
shortcut are unchanged; the plugin class becomes
SESSION-PROJECTION-CACHE-SERVICE, the session store, the projection registry, and
the storage domain facility are constructor arguments, the host's listener and
warning capabilities arrive the same way, and ACTIVATE keeps every disposer while
DEACTIVATE runs them in reverse.

The components load in the order PACKAGE, ERRORS, SPEC, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cosmokit"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.storage-domain"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "spec")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-projection-cache/tests"))))

(defsystem "eikonal.harness.native.session-projection-cache/tests"
  :description "FiveAM test suite for the native persisted projection cache"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.session-projection-cache"

               "eikonal.harness.native.storage"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.storage-protocol"
               "eikonal.harness.native.storage-json"
               "eikonal.harness.native.storage-domain"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-projection-cache/tests '#:run-tests)))
