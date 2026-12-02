(defsystem "eikonal.harness.core.agent"
  :description "Common Lisp port of the harness agent interface, registry, and initiator scope"
  :long-description
  "Port of @deepseek-ai/dsh-agent from TypeScript to Common Lisp.

The Agent interface, the live registry a factory publishes into, the
process-local initiator scope, the agent-subject event vocabulary, and the two
pure folds a consumer reads out of an agent log.

The original's `dsh-typert-protocol' peer is not a dependency here: the protocol
package is recorded as not ported, and what this package used it for was one
`ctx.inject(['typert'], …)' block registering two lookup tables plus two
declaration-merge tables, none of which has a consumer in this port.

`dsh-session' is a dependency because reading an event is a call here rather than
a property read, and `dsh-util-values' is not one: the original lists it as a peer
but only its `JsonValue' type is imported.  `dsh-system-prompt' is a dependency of
the test system rather than of this one: the agent only names that package's
`system-prompt/assemble' event."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.session"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "dispatch")
                             (:file "consumed-work")
                             (:file "model-selection")
                             (:file "projection")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.core.agent/tests"))))

(defsystem "eikonal.harness.core.agent/tests"
  :description "FiveAM test suite for the agent registry port"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.core.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "consumed-work")
                             (:file "model-selection")
                             (:file "agent")
                             (:file "initiator"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.core.agent/tests '#:run-tests)))
