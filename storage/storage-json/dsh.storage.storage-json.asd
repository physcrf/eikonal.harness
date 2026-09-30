(defsystem "dsh.storage.storage-json"
  :description "Common Lisp port of the harness JSON storage backend"
  :long-description
  "Port of @deepseek-ai/dsh-storage-json from TypeScript to Common Lisp.

The backend that keeps one human-readable JSON document per unit under a
configured root — a whole-unit file (`single` layout) or one document per record
(`per-record` layout) — and registers as `json` on the storage hub.

The medium is published by a durable atomic rewrite: a same-directory temp file
at #o600, fsynced, renamed over the target, then the parent directory fsynced.
That is why this system ports `atomic.ts' itself rather than reusing
DSH.UTIL.ATOMIC-WRITE, whose own documentation states crash durability is out of
scope while this backend's contract is durable once it answers.  Every promise
answers synchronously here.

`tests/contract.lisp' is the shared KV conformance suite the hub left unported,
as a callable harness this backend's spec runs against the JSON backend over a
scratch directory; see each source file header for its own differences."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis" "schemastery" "dsh.storage.storage" "dsh.util.json")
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
  :in-order-to ((test-op (test-op "dsh.storage.storage-json/tests"))))

(defsystem "dsh.storage.storage-json/tests"
  :description "FiveAM test suite for the harness JSON storage backend Common Lisp port"
  :depends-on ("dsh.storage.storage-json" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "contract")
                             (:file "json-backend"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.storage.storage-json/tests '#:run-tests)))