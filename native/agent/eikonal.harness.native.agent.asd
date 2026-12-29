(defsystem "eikonal.harness.native.agent"
  :description "The live agent registry and initiator scope as a native service"
  :long-description
  "Native port of core/agent.  The live agent interface, the pending-work
interface, the creation factory, the registry's aggregate state, the refusal
family, the fused dispatcher, the consumed-work fold, the model-selection
installer, and the host turn-boundary unit are all authored here.  The
upstream's `defservice' tail becomes AGENT-REGISTRY, a plain DEFINE-SERVICE class that
is not a framework service.  The registration context, the session-projection
registry, and the `internal/status' listener capability are constructor
arguments, so no body resolves a service through a context lookup.  ACTIVATE
registers the turn-boundary unit and the initiator lifecycle and keeps every
disposer; DEACTIVATE runs them in reverse, closing the initiator scope before
disposing it.

The components load in the order PACKAGE, ERRORS, TYPES, DISPATCH, CONSUMED-WORK,
MODEL-SELECTION, PROJECTION, INDEX."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.threads")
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
                             (:file "index")
                             ;; merged from native/llm-retry (RH3.4): the retry
                             ;; decision and its agent/request-error listener.
                             (:file "llm-retry-package")
                             (:file "llm-retry-retry")
                             (:file "llm-retry-plugin"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.agent/tests"))))

(defsystem "eikonal.harness.native.agent/tests"
  :description "FiveAM test suite for the native agent registry seam"
  :depends-on ("eikonal.harness.native.agent"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json"
               "eikonal.harness.native.host"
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
                             (:file "plugin"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.agent/tests '#:run-tests)))

(defsystem "eikonal.harness.native.agent/llm-retry.tests"
  :description "FiveAM suite for the llm retry policy merged into agent"
  :depends-on ("eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.host"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "llm-retry-package")
                             (:file "llm-retry-suite")
                             (:file "llm-retry-retry")
                             (:file "llm-retry-plugin"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.llm-retry/tests '#:run-tests)))
