(defsystem "eikonal.harness.llm.token-meter"
  :description "Common Lisp port of the harness replay-aware token meter"
  :long-description
  "Port of @deepseek-ai/dsh-token-meter from TypeScript to Common Lisp.

One replay-aware estimator: MEASURE prices a session's current request and context
pressure from its durable log without any model call, and three projection units
publish cumulative provider usage, context occupancy, and heuristic composition.
The estimator is shared by the service and the pure composition fold, so identical
content prices to identical numbers.

The service subclasses the `token-meter' seam class in
EIKONAL.HARNESS.COMPACTION.COMPACTION-BASIC and registers that seam's service name, which is
what satisfies compaction-basic's injection of it.

The components load in the order PACKAGE, ERRORS, ESTIMATE, SURFACE-FOLD,
ROUTE-PRICING, SURFACE-PROJECTION, USAGE-PROJECTION, BREAKDOWN-PROJECTION,
TURN-USAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               "alexandria" "cordis"
               "schemastery"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.core.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.llm"
               "eikonal.harness.compaction.compaction-basic")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "estimate")
                             (:file "surface-fold")
                             (:file "route-pricing")
                             (:file "surface-projection")
                             (:file "usage-projection")
                             (:file "breakdown-projection")
                             (:file "turn-usage")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.llm.token-meter/tests"))))

(defsystem "eikonal.harness.llm.token-meter/tests"
  :description "FiveAM test suite for the token-meter port"
  :depends-on (
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.llm.token-meter"
               "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.llm"
               "eikonal.harness.compaction.compaction-basic"
               "eikonal.harness.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.llm.token-meter/tests '#:run-tests)))
