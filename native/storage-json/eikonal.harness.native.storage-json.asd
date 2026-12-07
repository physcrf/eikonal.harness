(defsystem "eikonal.harness.native.storage-json"
  :description "The JSON storage backend as a native service"
  :long-description
  "Port of storage/storage-json.  The file-tree medium, both layouts, the
legacy bootstrap, the durable atomic publication, and the shared KV conformance
behaviour are unchanged.  The plugin tail becomes STORAGE-JSON-SERVICE, a plain
EIKONAL.HARNESS.NATIVE.SERVICE service: the storage hub instance, the row's
configuration, and the host's provide capability are constructor arguments, and
ACTIVATE registers the backend as `json' and provides the lifecycle-only service
key while DEACTIVATE withdraws both in reverse.

The backend object stays an
EIKONAL.HARNESS.NATIVE.STORAGE-PROTOCOL:STORAGE-BACKEND subclass registered in
the hub's named-backend table, so every consumer that resolves it through the hub
keeps working; the protocol vocabulary is the native protocol system's.

The components load in the order PACKAGE, ERRORS, FS, ATOMIC, FORMAT,
SINGLE-UNIT, PER-RECORD-UNIT, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.storage-protocol"
               "eikonal.harness.util.json"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.workspace-path")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "fs")
                             (:file "atomic")
                             (:file "format")
                             (:file "single-unit")
                             (:file "per-record-unit")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.storage-json/tests"))))

(defsystem "eikonal.harness.native.storage-json/tests"
  :description "FiveAM suite for the native JSON storage backend"
  :depends-on ("eikonal.harness.native.storage-json"
               "eikonal.harness.native.storage"

               "eikonal.harness.native.storage-protocol"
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
