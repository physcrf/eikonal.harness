(defsystem "dsh.core.agent"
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
               "dsh.util.timeout"
               "dsh.llm.llm"
               "dsh.core.scope"
               "dsh.core.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "dispatch")
                             (:file "consumed-work")
                             (:file "model-selection")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.core.agent/tests"))))

(defsystem "dsh.core.agent/tests"
  :description "FiveAM test suite for the agent registry port"
  :depends-on ("dsh.core.agent"
               "dsh.core.session"
               "dsh.core.scope"
               "dsh.core.system-prompt"
               "dsh.llm.llm"
               "dsh.util.timeout"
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
             (symbol-call '#:dsh.core.agent/tests '#:run-tests)))
