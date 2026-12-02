(defsystem "eikonal.harness.native.goal"
  :description "The goal service seam as a native service"
  :long-description
  "P3 migration of goal/goal.  The strict decoder, the pure replay fold, the
projection unit, the schemas, and the deployment defaults are copied unchanged;
the `cordis:defservice' tail becomes GOAL-SERVICE, a plain DEFINE-SERVICE class
that is not a `cordis:service'.  The agent registry, the projection registry, the
registration context, the listener capability, and the emitter capability are
constructor arguments, so no body resolves a service out of the surrounding
context; ACTIVATE keeps every disposer and DEACTIVATE runs them in reverse.

The system names the legacy package on purpose: it is the bridged anchor for the
transition.  +GOAL-SERVICE-NAME+, +GOAL-CHANGE-VERSION+, +GOAL-PROJECTION-KEY+,
+DEFAULT-MAX-GOAL-ROUNDS+, +MAX-SAFE-INTEGER+, and the whole refusal family are
imported and re-exported, so the key a consumer resolves and the condition a
legacy provider signals are the same objects under both spellings.  The ten
protocol members are generic functions specialized in both directions at the end
of INDEX.LISP: a legacy service dispatches a native consumer through the legacy
function, and a legacy caller over a native service reaches the same state through
the three slot accessors and CORDIS:SERVICE-CTX the legacy functions read.  The
bridge goes away with the legacy package.

`@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
repository, so `invariant.ts' — the durable-goal-stream diagnostic companion — and
its spec have no counterpart.  `client.ts' declares only wire shapes and is
likewise not ported.

The components load in the order PACKAGE, ERRORS, FOLD, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cl-ppcre"
               "schemastery"
               "cosmokit"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.goal.goal")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "fold")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.goal/tests"))))

(defsystem "eikonal.harness.native.goal/tests"
  :description "FiveAM test suite for the native goal seam"
  :depends-on ("eikonal.harness.test-support.agent-testkit"
               "eikonal.harness.native.goal"
               "eikonal.harness.test-support.goal-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "cl-ppcre"
               "schemastery"
               "cosmokit"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.values"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.session"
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
