(defsystem "eikonal.harness.native.session-persistence-jsonl"
  :description "The JSONL durable Session-persistence backend as a native service"
  :long-description
  "Port of session/session-persistence-jsonl.  The on-disk format, the
single-writer lease, the JSONL storage runtime, the whole-generation publication
layer, and the migration verifier are unchanged.  The plugin tail becomes
JSONL-SESSION-PERSISTENCE-SERVICE, a plain EIKONAL.HARNESS.NATIVE.SERVICE service
rather than a a framework service: the row's configuration and the host context the
persistence listeners file into are constructor arguments, ACTIVATE installs the
live session routing and keeps every disposer, and DEACTIVATE withdraws them in
reverse.  The class implements the seam's five operations directly, so a consumer
that spells
EIKONAL.HARNESS.NATIVE.SESSION-PERSISTENCE:SESSION-PERSISTENCE reaches it through
the same generic functions; the composition provides the instance under
+SESSION-PERSISTENCE-SERVICE-NAME+ through the compat adapter's `:provide' alist,
which is what keeps one implementation per context a property of the tree's
provide step.

Three platform substitutions are unchanged from the source port: the `flock(2)'
advisory lock is an exclusive `session.lock' file, the compression layer calls
libzstd through CFFI and refuses `:zstd' only when the shared library is absent,
and `win32.ts' is not ported.  Every operation remains synchronous.

HN1.6 adds an explicit dsh JSONL exchange layer: IMPORT-DSH-SESSION converts a
released dsh generation (or a current log) into a validated native v5 artifact,
and EXPORT-DSH-SESSION writes a current artifact back as dsh v4, reporting and
marking native-only rows.  The dsh v4 vocabulary is the last upstream
generation's, captured for classification; the exchange does not widen the
native reader's own vocabulary.

The components load in the order PACKAGE, ERRORS, ZSTD, FORMAT, DSH-EXCHANGE,
LEASE, STORAGE, GENERATION, MIGRATION-VERIFIER, INDEX."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.closed-set" "alexandria"
               "cffi"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.redaction"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.session.session-format-v3-to-v4"
               "eikonal.harness.session.session-format-v3-to-v4"
               "eikonal.harness.session.session-format-v3-to-v4"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "zstd")
                             (:file "format")
                             (:file "dsh-exchange")
                             (:file "lease")
                             (:file "storage")
                             (:file "generation")
                             (:file "migration-verifier")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-persistence-jsonl/tests"))))

(defsystem "eikonal.harness.native.session-persistence-jsonl/tests"
  :description "FiveAM test suite for the native JSONL persistence backend"
  :depends-on ("eikonal.harness.native.session-persistence-jsonl"

               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.session.session-format-v3-to-v4"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.redaction"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "format")
                             (:file "lease")
                             (:file "storage")
                             (:file "backend")
                             (:file "redaction")
                             (:file "zstd")
                             (:file "generation")
                             (:file "migration")
                             (:file "lease-backend")
                             (:file "released-migration")
                             (:file "dsh-exchange"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-persistence-jsonl/tests '#:run-tests)))
