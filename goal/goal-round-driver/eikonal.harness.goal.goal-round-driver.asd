(defsystem "eikonal.harness.goal.goal-round-driver"
  :description "Common Lisp port of the harness same-session goal-round driver"
  :long-description
  "Port of @deepseek-ai/dsh-goal-round-driver from TypeScript to Common Lisp.

One lifecycle driver over the public agent, session, and goal services: after an
admitted goal round converges it reserves at most one next round, and it fences
every race a competing prompt, a host pause, a cancellation, or a durability
checkpoint can open.

The components load in the order PACKAGE, PROMPT, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.goal.goal")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "prompt")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.goal.goal-round-driver/tests"))))

(defsystem "eikonal.harness.goal.goal-round-driver/tests"
  :description "FiveAM test suite for the same-session goal-round driver port"
  :depends-on ("eikonal.harness.goal.goal-round-driver"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.goal.goal"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "goal-round-driver"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.goal.goal-round-driver/tests '#:run-tests)))
