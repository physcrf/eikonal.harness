(defsystem "eikonal.harness.storage.storage-domain"
  :description "Common Lisp port of the harness storage domain data form"
  :long-description
  "Port of @deepseek-ai/dsh-storage-domain from TypeScript to Common Lisp.

The storage hub's first data form: schema-validated, change-emitting key-value
domains opened over named backends.  A domain is declared once with
DOMAIN-DEFINE — identity, version, layout, and record schemas — and that single
declaration is the source of both the durable unit descriptor and the validation
every stored record passes before it is served.

Record schemas are schemastery here rather than the original's zod: this port has
one validation library, so a second one would leave two places for a schema to
drift.  See each source file header for its own differences, and log.md §4.3.

The package's invariant companion (`invariant.ts' and its spec) is not ported,
with every other package's; see log.md §4.3."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis" "schemastery" "cosmokit" "eikonal.harness.storage.storage"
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
  :in-order-to ((test-op (test-op "eikonal.harness.storage.storage-domain/tests"))))

(defsystem "eikonal.harness.storage.storage-domain/tests"
  :description "FiveAM test suite for the harness storage domain Common Lisp port"
  :depends-on ("eikonal.harness.native.storage"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.storage.storage-domain" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "memory-backend")
                             (:file "domain"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.storage.storage-domain/tests '#:run-tests)))
