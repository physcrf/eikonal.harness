(defsystem "dsh.test-support.agent-loop-testkit"
  :description "Common Lisp port of the agent-loop test harness and Inbox stubs"
  :long-description
  "Port of @deepseek-ai/dsh-agent-loop-testkit from TypeScript to Common Lisp.

Shared service mounting, real AgentLoop drivers, and structural Inbox stubs for
agent-loop tests.  A caller keeps ownership of its contexts, adapters, optional
plugins, agents, and teardown: the harness mounts the standard prerequisite spine
and the production loop, and answers a driver that creates real Agents and claims
their durable pending input.

Every service it mounts is a ported sibling: `dsh-agent', `dsh-agent-loop',
`dsh-llm', `dsh-core.session', `dsh-session.session-projection',
`dsh-core.system-prompt', `dsh-core.tools', and `cordis'.  Upstream publishes no
invariant companion for this package — it owns only test helpers — so there is no
second system here either."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.agent-loop"
               "dsh.session.session-projection"
               "dsh.core.system-prompt"
               "dsh.core.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "inbox")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.test-support.agent-loop-testkit/tests"))))

(defsystem "dsh.test-support.agent-loop-testkit/tests"
  :description "FiveAM test suite for the agent-loop test harness port"
  :depends-on ("dsh.test-support.agent-loop-testkit"
               "cordis"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.agent-loop"
               "dsh.session.session-projection"
               "dsh.core.system-prompt"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "agent-loop-testkit"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.test-support.agent-loop-testkit/tests '#:run-tests)))
