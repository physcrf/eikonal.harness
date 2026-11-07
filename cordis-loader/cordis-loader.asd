(defsystem "cordis-loader"
  :description "Common Lisp port of the Cordis runtime plugin loader"
  :long-description
  "Port of @deepseek-ai/cordis-plugin-loader 1.0.3 from TypeScript to Common Lisp.

The loader owns an entry tree, resolves each entry's plugin by name, applies its
config, and keeps the running plugin graph in sync with entry updates.

Two parts of the original have no counterpart here and are not ported.  Its
internal.ts probes Node's own ESM loader to support hot module replacement, and
its config treats a YAML `!!js` tag as a JavaScript expression evaluated against
the loader context.  Plugin resolution is by name against an in-image table
instead of by module specifier, and configuration expressions are Lisp forms
written as (:EXPR FORM).  See expr.lisp.

The package definitions, configuration expressions, the entry tree, the isolation
hook, and the loader service are all here, which is every compile unit the port
has.  What is left of the original is its Node module loader and the `!!js`
configuration tag, both described above."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis" "cosmokit" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "expr")
                             (:file "entries")
                             (:file "isolate")
                             (:file "loader"))))
  :in-order-to ((test-op (test-op "cordis-loader/tests"))))

(defsystem "cordis-loader/tests"
  :description "FiveAM test suite for the Cordis loader Common Lisp port"
  :depends-on ("cordis-loader" "schemastery" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "expr")
                             (:file "entries")
                             (:file "isolate")
                             (:file "loader"))))
  :perform (test-op (operation component)
             (symbol-call '#:cordis-loader/tests '#:run-tests)))
