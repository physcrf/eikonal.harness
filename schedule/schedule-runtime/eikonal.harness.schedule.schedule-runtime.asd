(defsystem "eikonal.harness.schedule.schedule-runtime"
  :description "Host-wide schedule delivery: due tasks, delivery, and advancement"
  :long-description
  "Turns the host-task records the Schedule service manages into actual deliveries.

RUNTIME.LISP owns one tick: read the active tasks whose target has passed, deliver each
to its resolved Session, then advance the task to its next occurrence (or end it).  The
clock, the sleep, the Session lookups, and the append are seams so a test can run a whole
schedule without waiting; INSTALL-SCHEDULE-RUNTIME wires them to the mounted Session store
and the llm message constructor."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.session"
               "eikonal.harness.native.llm"
               "eikonal.harness.schedule.schedule"
               "cosmokit")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "runtime"))))
  :in-order-to ((test-op (test-op "eikonal.harness.schedule.schedule-runtime/tests"))))

(defsystem "eikonal.harness.schedule.schedule-runtime/tests"
  :description "FiveAM test suite for host-wide schedule delivery"
  :depends-on ("eikonal.harness.test-support.session-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.schedule.schedule-runtime"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.schedule.schedule-runtime/tests '#:run-tests)))
