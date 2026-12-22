(defsystem "eikonal.harness.native.goal"
  :description "The goal service seam as a native service"
  :long-description
  "Port of goal/goal.  The strict decoder, the pure replay fold, the
projection unit, the schemas, and the deployment defaults are copied unchanged;
the upstream's `defservice' tail becomes GOAL-SERVICE, a plain DEFINE-SERVICE class
that is not a framework service.  The agent registry, the projection registry, the
registration context, the listener capability, and the emitter capability are
constructor arguments, so no body resolves a service out of the surrounding
context; ACTIVATE keeps every disposer and DEACTIVATE runs them in reverse.

The system owns everything the module publishes: +GOAL-SERVICE-NAME+, the durable
constants, the deployment default, and the whole refusal family.  No legacy goal
package is named, and the ten protocol members are generic functions over this
class alone.

`@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
repository, so `invariant.ts' — the durable-goal-stream diagnostic companion — and
its spec have no counterpart.  `client.ts' declares only wire shapes and is
likewise not ported.

The components load in the order PACKAGE, ERRORS, FOLD, INDEX."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cl-ppcre"
               "eikonal.harness.native.config"
               "cosmokit"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection"
               ;; merged from native/goal-round-driver (RH3.4): the round driver
               ;; is the goal service's loop.
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "fold")
                             (:file "index")
                             ;; merged from native/goal-round-driver.
                             (:file "goal-round-driver-package")
                             (:file "goal-round-driver-prompt")
                             (:file "goal-round-driver-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.goal/tests"))))

(defsystem "eikonal.harness.native.goal/tests"
  :description "FiveAM test suite for the native goal seam"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.goal"
               "eikonal.harness.test-support"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "cl-ppcre"
               "eikonal.harness.native.config"
               "cosmokit"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.json"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "projection")
                             (:file "service")
                             (:file "replay"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.goal/tests '#:run-tests)))

(defsystem "eikonal.harness.native.goal/goal-round-driver.tests"
  :description "FiveAM suite for the goal round driver merged into goal"
  :depends-on ("eikonal.harness.native.goal"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "goal-round-driver-package")
                             (:file "goal-round-driver-suite")
                             (:file "goal-round-driver-goal-round-driver"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.goal-round-driver/tests
                          '#:run-tests)))
