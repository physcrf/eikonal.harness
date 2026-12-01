(defsystem "eikonal.harness.native.storage-domain"
  :description "The storage domain data form as a native service"
  :long-description
  "P3 migration of storage/storage-domain.  The domain declaration, its record
schemas, the change event, the open-domain runtime, the routed facility, and the
hub mount are unchanged; the plugin tail becomes STORAGE-DOMAIN-SERVICE, a plain
EIKONAL.HARNESS.NATIVE.SERVICE service: the storage hub instance, the row's
configuration, and the host's provide, emit, warn, and log-error capabilities are
constructor arguments, and ACTIVATE mounts the facility and keeps every disposer
while DEACTIVATE runs them in reverse.  The mounted facility is still reached
through the storage hub's `domain' form and still provided under the source
plugin's service key, so every consumer that resolves it keeps working.

The components load in the order PACKAGE, ERRORS, SPEC, EVENTS, DOMAIN, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "schemastery"
               "cosmokit"
               "eikonal.harness.native.service"
               "eikonal.harness.native.storage-protocol"
               "eikonal.harness.storage.storage-domain"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "spec")
                             (:file "events")
                             (:file "domain")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.storage-domain/tests"))))

(defsystem "eikonal.harness.native.storage-domain/tests"
  :description "FiveAM test suite for the native storage domain"
  :depends-on ("eikonal.harness.native.storage-domain"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.storage"
               "eikonal.harness.native.storage-json"
               "eikonal.harness.native.storage-protocol"
               "eikonal.harness.storage.storage-domain"
               "eikonal.harness.util.json"
               "eikonal.harness.util.test-support"
               "schemastery"
               "cordis"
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
