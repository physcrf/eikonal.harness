(defsystem "eikonal.harness.session.session-persistence-jsonl"
  :description "Common Lisp port of the JSONL durable Session-persistence backend"
  :long-description
  "Port of @deepseek-ai/dsh-session-persistence-jsonl from TypeScript to Common
Lisp.  Phase A ported the on-disk format helpers and the log scanner
(`format.ts'), the single-writer lease (`lease.ts'), and the JSONL storage
runtime — the concrete write/read handle and the backend's in-process
bookkeeping (`storage.ts').  Phase B completes the package with the whole-
generation publication layer (`generation.ts'), the generation verifier
(`migration-verifier.ts'), and the Cordis plugin itself (`index.ts': its config,
generation selection and publication, cold-log memo, discovery, and live
routing).

Three platform substitutions are recorded in the file headers.  The
`flock(2)' advisory lock is replaced by an exclusive `session.lock' file
(`O_CREAT|O_EXCL'); the compression layer calls libzstd in-process through CFFI
rather than through `node:zlib', and refuses `:zstd' with
`ZSTD-UNSUPPORTED-ERROR' only when that shared library is absent; and `win32.ts'
is not ported.  The migration verifier runs synchronously in the calling thread
rather than in a worker, and every operation is synchronous — there is no event
loop, no in-flight tracking, and no `AbortSignal'."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cffi"
               "cordis"
               "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.session.session-format"
               "eikonal.harness.session.session-format-catalog"
               "eikonal.harness.session.session-format-v2-to-v3"
               "eikonal.harness.session.session-format-v3-to-v4"
               "eikonal.harness.session.session-persistence"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "zstd")
                             (:file "format")
                             (:file "lease")
                             (:file "storage")
                             (:file "generation")
                             (:file "migration-verifier")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-persistence-jsonl/tests"))))

(defsystem "eikonal.harness.session.session-persistence-jsonl/tests"
  :description "FiveAM test suite for the JSONL persistence backend port"
  :depends-on ("eikonal.harness.session.session-persistence-jsonl"
               "eikonal.harness.core.session"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "cordis"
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
                             (:file "zstd")
                             (:file "generation")
                             (:file "migration")
                             (:file "lease-backend")
                             (:file "released-migration"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-persistence-jsonl/tests '#:run-tests)))
