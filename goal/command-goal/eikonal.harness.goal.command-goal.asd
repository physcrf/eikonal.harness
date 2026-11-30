(defsystem "eikonal.harness.goal.command-goal"
  :description "Common Lisp port of the harness human-facing /goal command"
  :long-description
  "Port of @deepseek-ai/dsh-command-goal from TypeScript to Common Lisp.

The Codex-shaped `/goal' command over the persisted same-session goal domain:
an empty line shows the status, the four control words pause, resume, clear, and
edit control, `edit <objective>' edits inline, and anything else is an objective.
The executor authenticates nothing itself — the goal service owns the durable
compare-and-set — and renders the live view without exposing its internals.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.util.values"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.agent"
               "eikonal.harness.goal.goal"
               "eikonal.harness.interaction.commands")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.goal.command-goal/tests"))))

(defsystem "eikonal.harness.goal.command-goal/tests"
  :description "FiveAM test suite for the human-facing /goal command port"
  :depends-on ("eikonal.harness.goal.command-goal"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.goal.goal"
               "eikonal.harness.interaction.commands"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.attachment.attachment"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "command-goal"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.goal.command-goal/tests '#:run-tests)))
