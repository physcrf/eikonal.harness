(defsystem "eikonal.harness.native.token-meter"
  :description "The replay-aware token meter as a native service"
  :long-description
  "Port of llm/token-meter.  The fixed estimator, the positional
surface plan/commit, the request-time route pricing, the three projection units,
and the per-turn accounting are unchanged; the plugin tail becomes TOKEN-METER-SERVICE,
whose registration context, projection registry, optional llm runtime, and
configuration arrive as constructor arguments, whose ACTIVATE validates the
configuration and keeps every registration's disposer, and whose DEACTIVATE runs
them in reverse.

The native class deliberately does not subclass the compaction seam's service
base, and is not itself a a framework service.  It is a plain
NATIVE.SERVICE:SERVICE that specializes the seam's two generics, so the adapter's
`:provide' mapping is what makes the instance visible to a compaction injection
under the shared `token-meter' key.

The components load in the order PACKAGE, ERRORS, ESTIMATE, SURFACE-FOLD,
ROUTE-PRICING, SURFACE-PROJECTION, USAGE-PROJECTION, BREAKDOWN-PROJECTION,
TURN-USAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.compaction-basic")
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.token-meter/tests"))))

(defsystem "eikonal.harness.native.token-meter/tests"
  :description "FiveAM suite for the native token-meter service"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.token-meter"

               "eikonal.harness.native.service"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.llm-deepseek"
               "eikonal.harness.native.compaction-basic"
               "eikonal.harness.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "calibration"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.token-meter/tests '#:run-tests)))
