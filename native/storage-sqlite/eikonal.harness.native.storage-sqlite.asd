(defsystem "eikonal.harness.native.storage-sqlite"
  :description "The SQLite storage backend's schema rules as a native system"
  :long-description
  "Native port of @deepseek-ai/dsh-storage-sqlite's provider-independent half: the
schema version and its mismatch refusal, the journal-mode set, the identifier
pattern, the physical table name, and the ordered open statements that stamp a
fresh database last.

The package is the native port's own.  The schema version, the journal-mode set,
the identifier pattern, the condition family (STORAGE-SQLITE-ERROR,
INVALID-UNIT-NAME-ERROR, INVALID-TABLE-NAME-ERROR,
UNSUPPORTED-JOURNAL-MODE-ERROR, and SCHEMA-VERSION-ERROR), and the DDL helpers
are authored here rather than imported from a legacy package.  The bare
`Error` sites the original threw for a bad name or journal mode became classes
with stable codes; each report keeps the wording the original interpolated,
which is what the ported tests assert.

The module has no Cordis plugin and no service: it is a library of schema
decisions, so there is no `cordis:context-get', no define-service class, and no
disposable effect here.  It does not depend on
EIKONAL.HARNESS.NATIVE.STORAGE-PROTOCOL because it is the schema half of a
backend that this checkout does not build (see below), and keeping the rules
free-standing keeps that missing driver visible.

Not ported: the SQLite driver, the KV unit implementation, and the migration
runner.  Those need SQLite bindings this checkout does not carry; the port
reports that rather than inventing a binding.

Components load in the order PACKAGE, SCHEMA."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "schema"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.storage-sqlite/tests"))))

(defsystem "eikonal.harness.native.storage-sqlite/tests"
  :description "FiveAM suite for the native SQLite storage schema rules"
  :depends-on ("eikonal.harness.native.storage-sqlite"
               "fiveam"
               "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.storage-sqlite/tests
                          '#:run-tests)))
