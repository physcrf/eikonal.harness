(defsystem "dsh.skill.tool-skill"
  :description "Common Lisp port of the harness model-facing skill loader and its session catalog"
  :long-description
  "Port of @deepseek-ai/dsh-tool-skill from TypeScript to Common Lisp.

Registers the model-facing `skill' loader, publishes the durable session skill
catalog on the step that resolves that exact tool registration, and turns a
user's `/name' gesture into injected instructions.  `src/index.ts' is the
package's whole runtime content; the type-only imports of `dsh-agent',
`dsh-llm', and `dsh-session' contribute no value, and the catalog's source shape
is a plist nothing has to declare.  See src/index.lisp for the deviations, chief
among them the MD5 digest that stands in for the original's SHA-256."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "cl-ppcre"
               "sb-md5"
               "schemastery"
               "dsh.skill.skill"
               "dsh.core.tools"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.llm.llm"
               "dsh.util.json"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "catalog")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.skill.tool-skill/tests"))))

(defsystem "dsh.skill.tool-skill/tests"
  :description "FiveAM test suite for the skill loader and catalog port"
  :depends-on ("dsh.skill.tool-skill"
               "dsh.core.tools"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.llm.llm"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "catalog")
                             (:file "tool"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.skill.tool-skill/tests '#:run-tests)))