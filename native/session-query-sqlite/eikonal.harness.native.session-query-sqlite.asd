(defsystem "eikonal.harness.native.session-query-sqlite"
  :description "The SQLite session-search index's provider-independent query rules as a native system"
  :long-description
  "Native port of @deepseek-ai/dsh-session-query-sqlite's provider-independent half:
the portable binding and FTS5 predicate budgets, phrase quoting, marker
sanitization, page-size normalization, and the cursor rule.

The package is the native port's own.  SESSION-QUERY-SQLITE-ERROR and its
readers, the launcher key, the page limits, the reserved highlight markers, and
the SQLite ceilings are authored here rather than imported from a legacy
package.  The closed availability vocabulary is declared with
EIKONAL.HARNESS.UTIL.CLOSED-SET, and the condition family is the module's own so
the service code the legacy provider reported is still what a caller routes on.

The module has no Cordis plugin and no service: it is a library of pure
decisions that compile filters into parameterized SQL fragments and normalize
search text, so there is no `cordis:context-get', no define-service class, and
no disposable effect here.

Not ported: the schema, the connection, the query builders, the snippet
algorithm's FTS5 host, and the service; those need SQLite bindings this checkout
does not carry, and the port reports that rather than inventing a driver.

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
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-query-sqlite/tests"))))

(defsystem "eikonal.harness.native.session-query-sqlite/tests"
  :description "FiveAM suite for the native SQLite index query rules"
  :depends-on ("eikonal.harness.native.session-query-sqlite"
               "fiveam"
               "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "where")
                             (:file "snippet"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-query-sqlite/tests
                          '#:run-tests)))
