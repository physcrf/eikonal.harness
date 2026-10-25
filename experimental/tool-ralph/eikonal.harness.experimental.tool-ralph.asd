(defsystem "eikonal.harness.experimental.tool-ralph"
  :description "Common Lisp port of the Ralph tool's handoff decisions"
  :long-description
  "Port of @deepseek-ai/dsh-tool-ralph's decision half: the deployment policy, the
structured round report's validation rules, and one round's outcome.

Not ported: registering the tool and running the workflow loop (fresh child per round,
schema-constrained answer); those are the composition over these rules.

Components load in the order PACKAGE, HANDOFF."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "handoff"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.tool-ralph/tests"))))

(defsystem "eikonal.harness.experimental.tool-ralph/tests"
  :description "FiveAM test suite for the Ralph tool port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.tool-ralph" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.tool-ralph/tests '#:run-tests)))
