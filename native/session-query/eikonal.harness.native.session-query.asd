(defsystem "eikonal.harness.native.session-query"
  :description "The session query's provider-independent filters as a native system"
  :long-description
  "Native port of @deepseek-ai/dsh-session-query's provider-independent predicates:
materializing logical-session and event filters, applying them with AND across
clauses, and compiling a literal text filter into a case-insensitive scanner.

The package is the native port's own.  SESSION-QUERY-ERROR and its readers, the
clause-kind/value tables, the three service defaults, the closed error taxonomy,
and the cursor helper are authored here rather than imported from a legacy
package; the session vocabulary this module folds is
EIKONAL.HARNESS.NATIVE.SESSION's, and the fold, the surface accessors and the
session constructors are that package's protocol generic functions.

The module has no plugin and no service: it is a library of pure
decisions over session snapshots and event plists, so there is no
a context lookup, no define-service class, and no disposable effect here.
A caller supplies the live and persisted snapshots as values.

Not ported: the SQLite provider's query-rule half is the sibling
EIKONAL.HARNESS.NATIVE.SESSION-QUERY-SQLITE system, and neither it nor this
module carries the observation/tracing stream or the tool surface; those belong
to the host.

Components load in the order PACKAGE, FILTERS, EXTRACTION, CONFIG, DOCUMENTS,
CORPUS."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria" "cl-ppcre" "uiop" "eikonal.harness.native.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "filters")
                             (:file "extraction")
                             (:file "config")
                             (:file "documents")
                             (:file "corpus")
                             ;; merged from experimental/tool-session-query.
                             (:file "tool-session-query-package")
                             (:file "tool-session-query-input"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-query/tests"))))

(defsystem "eikonal.harness.native.session-query/tests"
  :description "FiveAM suite for the native session query filters"
  :depends-on ("eikonal.harness.native.session-query"
               "eikonal.harness.native.session"
               "fiveam"
               "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "extraction")
                             (:file "documents")
                             (:file "corpus")
                             ;; merged from experimental/tool-session-query/tests.
                             (:file "tool-session-query-package")
                             (:file "tool-session-query-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-query/tests '#:run-tests)))

(defsystem "eikonal.harness.native.session-query/tool-session-query.tests"
  :description "FiveAM suite for the session-query tool input merged into session-query"
  :depends-on ("eikonal.harness.native.session-query"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "tool-session-query-package")
                             (:file "tool-session-query-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.tool-session-query/tests
                          '#:run-tests)))
