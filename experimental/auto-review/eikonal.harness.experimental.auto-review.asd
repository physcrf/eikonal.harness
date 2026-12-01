(defsystem "eikonal.harness.experimental.auto-review"
  :description "Common Lisp port of the auto-review authorization gate"
  :long-description
  "Port of @deepseek-ai/dsh-experimental-auto-review from TypeScript to Common Lisp.

POLICY.LISP carries the reviewer's fixed policy text and renders the review
request's four data sections; DECISION.LISP parses the closed risk/decision
protocol a reviewer answers.

Not ported yet: the tool interception listener, the request assembly from session
history, and the approval-policy wiring.  See log.md.

Components load in the order PACKAGE, POLICY, DECISION."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "cl-ppcre"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.tools"
               "eikonal.harness.native.llm"
               "eikonal.harness.interaction.user-approval"
               "eikonal.harness.interaction.permission-presets"
               "eikonal.harness.session.working-directory")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "policy")
                             (:file "decision")
                             (:file "classification")
                             (:file "assembly")
                             (:file "interceptor"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.auto-review/tests"))))

(defsystem "eikonal.harness.experimental.auto-review/tests"
  :description "FiveAM test suite for the auto-review port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.auto-review"
               "eikonal.harness.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.auto-review/tests '#:run-tests)))
