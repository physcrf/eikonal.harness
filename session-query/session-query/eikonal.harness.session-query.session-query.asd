(defsystem "eikonal.harness.session-query.session-query"
  :description "Common Lisp port of the session query's filter layer"
  :long-description
  "Port of @deepseek-ai/dsh-session-query's provider-independent predicates: materializing
logical-session and event filters, applying them with AND across clauses, and compiling a
literal text filter into a case-insensitive scanner.

Not ported (yet): the corpus, the SQLite provider, the observation/tracing stream, and the
tool surface.

Components load in the order PACKAGE, FILTERS, EXTRACTION, CONFIG, DOCUMENTS, CORPUS."
  :version "0.1.0"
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
                             (:file "corpus"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session-query.session-query/tests"))))

(defsystem "eikonal.harness.session-query.session-query/tests"
  :description "FiveAM test suite for the session query filters"
  :depends-on ("eikonal.harness.session-query.session-query" "eikonal.harness.native.session" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "extraction")
                             (:file "documents")
                             (:file "corpus"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session-query.session-query/tests '#:run-tests)))
