(defsystem "dsh.goal.goal-round-driver"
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
  :depends-on ("cordis"
               "dsh.util.json"
               "dsh.util.timeout"
               "dsh.util.values"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.goal.goal")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "prompt")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.goal.goal-round-driver/tests"))))

(defsystem "dsh.goal.goal-round-driver/tests"
  :description "FiveAM test suite for the same-session goal-round driver port"
  :depends-on ("dsh.goal.goal-round-driver"
               "cordis"
               "dsh.util.json"
               "dsh.util.values"
               "dsh.util.timeout"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.agent-loop"
               "dsh.goal.goal"
               "dsh.session.session-projection"
               "dsh.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "goal-round-driver"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.goal.goal-round-driver/tests '#:run-tests)))