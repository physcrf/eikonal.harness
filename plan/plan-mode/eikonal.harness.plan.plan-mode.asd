(defsystem "eikonal.harness.plan.plan-mode"
  :description "Common Lisp port of the harness plan-mode collaboration state"
  :long-description
  "Port of @deepseek-ai/dsh-plan-mode from TypeScript to Common Lisp.

Plan mode as logged per-agent collaboration state: while active, a
deployment-owned guidance section joins each model request, and `exit_plan_mode'
presents the completed plan for user review.  The `plan' session projection folds
the log, so resume and fork restore the state.  The exit tool stays registered
while plan mode is inactive, so entering or leaving plan mode changes only the
prompt section, never the request tool catalog.

Two seams this package consumes upstream are not ported here.  The `/plan'
command (`@deepseek-ai/dsh-commands', the `ctx.commands' registry) and the review
channel (`@deepseek-ai/dsh-user-questions', the `ctx.get('userQuestions')' seam)
have no counterpart in this port, so the command contribution is omitted and the
exit tool degrades through upstream's own absence refusal; see `src/index.lisp'
and the test file headers for the cases that follow from that."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "cl-ppcre"
               "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.plan.plan-mode/tests"))))

(defsystem "eikonal.harness.plan.plan-mode/tests"
  :description "FiveAM test suite for the plan-mode port"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.plan.plan-mode"
               "cordis"
               "cl-ppcre"
               "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.agent-loop"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "projection")
                             (:file "controller")
                             (:file "tool"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.plan.plan-mode/tests '#:run-tests)))
