(defsystem "eikonal.harness.storage.storage-sqlite"
  :description "Common Lisp port of the SQLite storage backend's schema rules"
  :long-description
  "Port of @deepseek-ai/dsh-storage-sqlite's provider-independent half: the schema version and its
mismatch refusal, the journal-mode set, the identifier pattern, the physical table name, and the
ordered open statements that stamp a fresh database last.

Not ported (yet): the driver, the KV unit implementation, and the migration runner.

Components load in the order PACKAGE, SCHEMA."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "schema"))))
  :in-order-to ((test-op (test-op "eikonal.harness.storage.storage-sqlite/tests"))))

(defsystem "eikonal.harness.storage.storage-sqlite/tests"
  :description "FiveAM test suite for the SQLite storage schema rules"
  :depends-on ("eikonal.harness.storage.storage-sqlite" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.storage.storage-sqlite/tests '#:run-tests)))
