(defsystem "dsh.skill.skill-badge"
  :description "Common Lisp port of the bundled dsh-badge skill provider"
  :long-description
  "Port of @deepseek-ai/dsh-skill-badge from TypeScript to Common Lisp.

One bundled skill provider: it publishes the `dsh-badge` skill, whose body is the
shipped `assets/dsh-badge.md`, on `ctx.skills`.  The PNG the body references is
shipped beside it unchanged.

The assets are data, not components: ASSETS-DIRECTORY resolves them beside this
system's definition, so a deployment that loads the system can read them without a
packaging step.

The components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "dsh.skill.skill")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.skill.skill-badge/tests"))))

(defsystem "dsh.skill.skill-badge/tests"
  :description "FiveAM test suite for the bundled badge skill provider port"
  :depends-on ("dsh.skill.skill-badge"
               "cordis"
               "dsh.skill.skill"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.skill.skill-badge/tests '#:run-tests)))
