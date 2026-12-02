(defsystem "eikonal.harness.native.plan-mode"
  :description "The plan-mode controller as a native service"
  :long-description
  "P3 migration of plan/plan-mode.  Plan mode as logged per-agent collaboration
state is unchanged: while active a deployment-owned guidance section joins each
model request, and `exit_plan_mode' presents the completed plan for user review.
The `plan' session projection folds the log, so resume and fork restore the state.
The exit tool stays registered while plan mode is inactive, so entering or leaving
plan mode changes only the prompt section, never the request tool catalog.

The Cordis DEFSERVICE tail becomes a plain DEFINE-SERVICE class whose registration
context, tool registry, prompt registry, projection registry, optional agent
registry, and configuration are constructor arguments, so no body resolves a
service through `cordis:context-get'.  ACTIVATE registers the pre-step listener,
the prompt section, the projection unit, and the exit tool, keeping every
disposer; DEACTIVATE runs them in reverse.

Two seams this package consumes upstream are still not ported here.  The `/plan'
command (`@deepseek-ai/dsh-commands', the `ctx.commands' registry) and the review
channel (`@deepseek-ai/dsh-user-questions', the `ctx.get('userQuestions')' seam)
have no counterpart in this port, so the command contribution is omitted and the
exit tool degrades through upstream's own absence refusal; see `src/index.lisp'
and the test file headers for the cases that follow from that.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cl-ppcre"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.plan-mode/tests"))))

(defsystem "eikonal.harness.native.plan-mode/tests"
  :description "FiveAM test suite for the native plan-mode controller"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.plan-mode"
               "eikonal.harness.native.compat"
               "cordis"
               "cl-ppcre"
               "eikonal.harness.native.config"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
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
             (symbol-call '#:eikonal.harness.native.plan-mode/tests '#:run-tests)))
