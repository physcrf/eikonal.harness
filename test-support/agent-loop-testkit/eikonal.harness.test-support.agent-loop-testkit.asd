(defsystem "eikonal.harness.test-support.agent-loop-testkit"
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
  :depends-on ("eikonal.harness.test-support.llm-testkit" "cordis"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.agent-testkit"
               "eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.native.compat")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "inbox")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.test-support.agent-loop-testkit/tests"))))

(defsystem "eikonal.harness.test-support.agent-loop-testkit/tests"
  :description "FiveAM test suite for the agent-loop test harness port"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.agent-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.agent-loop-testkit"
               "cordis"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.system-prompt"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "agent-loop-testkit"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.test-support.agent-loop-testkit/tests '#:run-tests)))
