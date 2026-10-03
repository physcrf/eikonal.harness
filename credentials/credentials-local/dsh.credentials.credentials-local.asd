(defsystem "dsh.credentials.credentials-local"
  :description "Common Lisp port of the file-backed credentials provider"
  :long-description
  "Port of @deepseek-ai/dsh-credentials-local from TypeScript to Common Lisp.

One document under the user's harness home holds every provider-managed
credential, layered against the launching environment by how much each layer is
trusted: the inherited process environment wins read-only, the managed document
looses to it and beats the invoking directory's `.env`, which beats the harness
home's `.env`.  Every write re-reads the document under a cross-process writer
lock before patching only its own entry, and a record mutation runs its caller's
decision under that same lock, so a rotating credential is never lost between
processes.

Two parts of the original are not ported, and both are recorded as boundaries.
The `chokidar` watcher and its `watch`/`debounceMs` configuration are gone,
because this port has no file watcher anywhere; an external edit is therefore
folded in when the next write reconciles from disk rather than hot-published on
arrival, which is the same reconcile the original performed before every write.
And the YAML reader with its comment-preserving document is gone, because this
port has no YAML library; the document is JSON, and a section entry is patched
as a value in the parsed document.  See src/index.lisp for the rest."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.credentials.credentials" "dsh.util.json" "dsh.util.values"
               "dsh.util.atomic-write" "dsh.util.home-paths"
               "dsh.util.launch-environment" "schemastery" "cordis")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "document")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.credentials.credentials-local/tests"))))

(defsystem "dsh.credentials.credentials-local/tests"
  :description "FiveAM test suite for the file-backed credentials provider Common Lisp port"
  :depends-on ("dsh.credentials.credentials-local" "dsh.util.launch-environment" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "local")
                             (:file "records")
                             (:file "migration")
                             (:file "fanout"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.credentials.credentials-local/tests '#:run-tests)))
