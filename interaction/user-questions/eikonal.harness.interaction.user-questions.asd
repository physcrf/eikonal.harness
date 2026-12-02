(defsystem "eikonal.harness.interaction.user-questions"
  :description "Common Lisp port of the harness user-questions capability seam"
  :long-description
  "Port of @deepseek-ai/dsh-user-questions from TypeScript to Common Lisp.

The service (`ctx.userQuestions', registered here as the `user-questions' symbol)
validates one human-interaction request and dispatches it through the
Agent-scoped answerer waterfall.  It is the seam the model-facing tool
(`eikonal.harness.interaction.tool-ask-user') asks through and that UI packages compose
answerers onto.

`types.ts' has no runtime content, so the question, answer, and event shapes
live in the docstrings of the functions that carry them.  See src/index.lisp for
the deviations."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "timed")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.interaction.user-questions/tests"))))

(defsystem "eikonal.harness.interaction.user-questions/tests"
  :description "FiveAM test suite for the user-questions capability seam port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.interaction.user-questions"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values"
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
             (symbol-call '#:eikonal.harness.interaction.user-questions/tests '#:run-tests)))
