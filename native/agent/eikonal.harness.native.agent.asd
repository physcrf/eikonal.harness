(defsystem "eikonal.harness.native.agent"
  :description "The live agent registry and initiator scope as a native service"
  :long-description
  "P3 migration of core/agent.  The live agent interface, the pending-work
interface, the fused dispatcher, the consumed-work fold, the model-selection
installer, and the host turn-boundary unit are copied; the `cordis:defservice'
tail becomes AGENT-REGISTRY, a plain DEFINE-SERVICE class that is not a
`cordis:service'.  The registration context, the session-projection registry, and
the `internal/status' listener capability are constructor arguments, so no body
resolves a service through `cordis:context-get'.  ACTIVATE registers the
turn-boundary unit and the initiator lifecycle and keeps every disposer;
DEACTIVATE runs them in reverse, closing the initiator scope before disposing it.

The system names the legacy package on purpose: it is the bridged anchor for the
transition.  +AGENTS-SERVICE-NAME+, the AGENT, INBOX, and AGENT-FACTORY classes,
their accessors and generic functions, the AGENT-EVENT-DISPATCH, CONSUMED-WORK,
and MODEL-SELECTION-REF structures, the turn-boundary projection unit, and the
whole refusal family are imported and re-exported, so the key a consumer resolves
and the condition a legacy provider signals are the same objects under both
spellings.  The registry's aggregate is shared too: the native class names its
slots with the legacy accessors and uses the legacy entry structure and initiator
variable, so a legacy plain function operates on a native instance and a native
plain function operates on the legacy provider the tree still mounts.  The bridge
goes away with the legacy package.

The components load in the order PACKAGE, TYPES, DISPATCH, CONSUMED-WORK,
MODEL-SELECTION, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.core.agent")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "types")
                             (:file "dispatch")
                             (:file "consumed-work")
                             (:file "model-selection")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.agent/tests"))))

(defsystem "eikonal.harness.native.agent/tests"
  :description "FiveAM test suite for the native agent registry seam"
  :depends-on ("eikonal.harness.native.agent"
               "eikonal.harness.test-support.agent-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values"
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
                             (:file "initiator")
                             (:file "bridge"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.agent/tests '#:run-tests)))
