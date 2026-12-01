(defsystem "eikonal.harness.session-query.session-query-sqlite"
  :description "Common Lisp port of the SQLite session-search index's query rules"
  :long-description
  "Port of @deepseek-ai/dsh-session-query-sqlite's provider-independent half: the portable binding
and FTS5 predicate budgets, phrase quoting, marker sanitization, page-size normalization, and the
cursor rule.

Not ported (yet): the schema, the connection, the query builders, the snippet algorithm, and the
service.

Components load in the order PACKAGE, QUERY, WHERE, SNIPPET."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "eikonal.harness.util.closed-set")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "query")
                             (:file "where")
                             (:file "snippet"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session-query.session-query-sqlite/tests"))))

(defsystem "eikonal.harness.session-query.session-query-sqlite/tests"
  :description "FiveAM test suite for the SQLite index query rules"
  :depends-on ("eikonal.harness.session-query.session-query-sqlite" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "where")
                             (:file "snippet"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session-query.session-query-sqlite/tests '#:run-tests)))
