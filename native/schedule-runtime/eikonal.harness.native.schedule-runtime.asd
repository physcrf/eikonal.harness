(defsystem "eikonal.harness.native.schedule-runtime"
  :description "Host-wide schedule delivery as a native service"
  :long-description
  "P3 migration of schedule/schedule-runtime.  One tick reads the active host
tasks whose target has passed, delivers each to its resolved Session, and
advances it to its next occurrence (or ends it); the clock, the sleep, the
Session store, and the append stay injected seams, so a test runs a whole
schedule without waiting.

The plugin tail becomes SCHEDULE-RUNTIME-SERVICE, a plain DEFINE-SERVICE class:
the registration context, the Session store, the task store, and the interval
are constructor arguments, so no body resolves a service through
`cordis:context-get'.  ACTIVATE constructs the loop over those seams and
DEACTIVATE stops its thread, which is the effect the legacy `ctx.onDispose'
callback owned.  START and STOP stay separate entry points because a deployment
may mount the service and drive TICK itself.

The components load in the order PACKAGE, RUNTIME."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.schedule"
               "eikonal.harness.native.session"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "cosmokit")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "runtime"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.schedule-runtime/tests"))))

(defsystem "eikonal.harness.native.schedule-runtime/tests"
  :description "FiveAM suite for host-wide schedule delivery"
  :depends-on ("eikonal.harness.test-support.session-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.schedule-runtime"
               "eikonal.harness.native.schedule"
               "eikonal.harness.native.session"
               "eikonal.harness.native.llm"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.schedule-runtime/tests '#:run-tests)))
