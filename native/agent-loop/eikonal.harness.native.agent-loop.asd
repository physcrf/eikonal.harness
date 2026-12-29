(defsystem "eikonal.harness.native.agent-loop"
  :description "The concrete agent loop as a native service"
  :long-description
  "Port of core/agent-loop.  The projections, the durable inbox, the
assistant-stream attempt, the tool-call entry point, and the default driver are
copied; the upstream's `defservice' tail becomes AGENT-LOOP-SERVICE, a plain
DEFINE-SERVICE class that is not a framework service.

Every deployment the loop is built on is a constructor argument — the
registration context, the agent registry, the session store, the tool registry,
the prompt registry, the projection registry, and the optional settings and
persistence services — so no driver body resolves a service through
a context lookup.  ACTIVATE registers the inbox projection, the agent factory,
the two route prompt variables, and the settings section, keeping every disposer;
DEACTIVATE runs them in reverse, so unloading the providing fiber withdraws the
agents, the factory effect, the projection, and the settings section together.

The module now owns its consumer-visible service key: +AGENT-LOOP-SERVICE-NAME+ is
defined here as the symbol AGENT-LOOP-SERVICE, and the adapter's `:provide' alist
maps the service's own name onto it.  Every other name the module publishes — the
refusal family, the settings namespace, and the launcher's identity property — is
re-homed in the native package too."

  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "cosmokit"
               "eikonal.harness.native.config"
               "lparallel"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.threads"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "constants")
                             (:file "errors")
                             (:file "runtime-context")
                             (:file "inbox")
                             (:file "assistant-stream")
                             (:file "tool-calls")
                             (:file "agent")
                             (:file "runner")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.agent-loop/tests"))))

(defsystem "eikonal.harness.native.agent-loop/tests"
  :description "FiveAM test suite for the native agent-loop service"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.boot.turn"

               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "runtime-context")
                             (:file "inbox")
                             (:file "assistant-stream")
                             (:file "tool-calls")
                             (:file "agent")
                             (:file "plugin")
                             (:file "tool-order")
                             (:file "request-error")
                             (:file "system-prompt-projection")
                             (:file "settings")
                             (:file "properties")
                             (:file "request-reconstruction")
                             (:file "system-prompt-admission")
                             (:file "request-freeze")
                             (:file "scope-lifecycle")
                             (:file "durable-retention")
                             (:file "cancel")
                             (:file "interception")
                             (:file "coverage-edges")
                             (:file "agent-initiator")
                             (:file "recovery-turn")
                             (:file "budget")
                             (:file "runner"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.agent-loop/tests '#:run-tests)))
