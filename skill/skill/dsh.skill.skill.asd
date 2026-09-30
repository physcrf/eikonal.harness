(defsystem "dsh.skill.skill"
  :description "Common Lisp port of the harness agent skill provider registry"
  :long-description
  "Port of @deepseek-ai/dsh-skill from TypeScript to Common Lisp.

The Service Definition role of the skill capability seam: provider plugins
register synchronously and decide where skills come from, while this service
merges their catalogs into the scoped layer store, resolves the winning skill for
a name, and renders the winning definition for the model.  `src/index.ts' is the
package's whole runtime content; the type-only imports of `dsh-llm',
`dsh-scope', and `schemastery' contribute no value.  See src/index.lisp for the
deviations, chief among them synchronous providers and the structure-typed
observation and invocation policy."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "cl-ppcre"
               "schemastery"
               "dsh.core.scope"
               "dsh.util.timeout"
               "dsh.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.skill.skill/tests"))))

(defsystem "dsh.skill.skill/tests"
  :description "FiveAM test suite for the agent skill provider registry port"
  :depends-on ("dsh.skill.skill"
               "dsh.core.scope"
               "dsh.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry")
                             (:file "rendering"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.skill.skill/tests '#:run-tests)))