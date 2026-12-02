(defsystem "eikonal.harness.native.schedule"
  :description "Schedule input validation, the host-task model, and the durable fold, native"
  :long-description
  "P3 migration of schedule/schedule.  The input taxonomy, the durable fold, the
record decoders, the wall-clock and range rules, the cron dialect, the host-task
model and its stores, the delivery history, the update rules, the model-facing
view, and the timer driver are authored here under the native package.

The module is a library, not a service: upstream's schedule package is the
domain half a runtime and a tool layer consume, and nothing in it registers a
Cordis plugin, so there is no ACTIVATE/DEACTIVATE to state.  The runtime and the
tools that consume it are native services in their own systems.

The components load in the order PACKAGE, INPUT, FOLD, DECODE, WALL, RRULE,
TIMING, HOST-TASK, HOST-SERVICE, FILE-STORE, CRON, DELIVERY, UPDATE, VIEW,
RUNTIME, SERVICE, DRIVER."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cl-ppcre"
               "uiop"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.time")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "input")
                             (:file "fold")
                             (:file "decode")
                             (:file "wall")
                             (:file "rrule")
                             (:file "timing")
                             (:file "host-task")
                             (:file "host-service")
                             (:file "file-store")
                             (:file "cron")
                             (:file "delivery")
                             (:file "update")
                             (:file "view")
                             (:file "runtime")
                             (:file "service")
                             (:file "driver"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.schedule/tests"))))

(defsystem "eikonal.harness.native.schedule/tests"
  :description "FiveAM suite for the native Schedule domain"
  :depends-on ("alexandria"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.schedule"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "fold")
                             (:file "decode")
                             (:file "wall")
                             (:file "rrule")
                             (:file "timing")
                             (:file "host-task")
                             (:file "host-service")
                             (:file "file-store")
                             (:file "cron")
                             (:file "delivery")
                             (:file "update")
                             (:file "view")
                             (:file "runtime")
                             (:file "service")
                             (:file "driver")
                             (:file "framing")
                             (:file "deliver"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.schedule/tests '#:run-tests)))
