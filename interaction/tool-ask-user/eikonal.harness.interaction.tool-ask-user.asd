(defsystem "eikonal.harness.interaction.tool-ask-user"
  :description "Common Lisp port of the harness model-facing ask_user_question tool"
  :long-description
  "Port of @deepseek-ai/dsh-tool-ask-user from TypeScript to Common Lisp.

The model-facing Consumer of the `ctx.userQuestions' capability seam: the
`ask_user_question' tool hands the model's questions to the seam, which pauses
until a UI provider returns a human answer, and feeds that answer back into the
agent loop as an ordinary tool result.

There is no errors.lisp.  The original authors no failure of its own: it forwards
whatever the user-questions seam refuses with — `user-question-error', already
defined by EIKONAL.HARNESS.INTERACTION.USER-QUESTIONS — and the tool runtime turns that into
the structured `isError' result.  A package-local condition class would carry no
code the seam does not already carry, so the module has none.

See src/index.lisp for the deviations."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.core.tools"
               "eikonal.harness.interaction.user-questions"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")
                             (:file "timed"))))
  :in-order-to ((test-op (test-op "eikonal.harness.interaction.tool-ask-user/tests"))))

(defsystem "eikonal.harness.interaction.tool-ask-user/tests"
  :description "FiveAM test suite for the model-facing ask_user_question tool port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.interaction.tool-ask-user"
               "eikonal.harness.core.agent"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.core.session"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.tools"
               "eikonal.harness.interaction.user-questions"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-ask-user"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.interaction.tool-ask-user/tests '#:run-tests)))
