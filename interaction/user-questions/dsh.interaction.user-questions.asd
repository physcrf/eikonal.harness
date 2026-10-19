(defsystem "dsh.interaction.user-questions"
  :description "Common Lisp port of the harness user-questions capability seam"
  :long-description
  "Port of @deepseek-ai/dsh-user-questions from TypeScript to Common Lisp.

The service (`ctx.userQuestions', registered here as the `user-questions' symbol)
validates one human-interaction request and dispatches it through the
Agent-scoped answerer waterfall.  It is the seam the model-facing tool
(`dsh.interaction.tool-ask-user') asks through and that UI packages compose
answerers onto.

`types.ts' has no runtime content, so the question, answer, and event shapes
live in the docstrings of the functions that carry them.  See src/index.lisp for
the deviations."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "dsh.core.agent"
               "dsh.core.scope"
               "dsh.llm.llm"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "timed")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.interaction.user-questions/tests"))))

(defsystem "dsh.interaction.user-questions/tests"
  :description "FiveAM test suite for the user-questions capability seam port"
  :depends-on ("dsh.interaction.user-questions"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.scope"
               "dsh.llm.llm"
               "dsh.util.timeout"
               "dsh.util.values"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "timed")
                             (:file "user-questions"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.interaction.user-questions/tests '#:run-tests)))