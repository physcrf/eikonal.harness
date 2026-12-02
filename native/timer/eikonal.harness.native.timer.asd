(defsystem "eikonal.harness.native.timer"
  :description "The disposable timer helpers as a native service"
  :long-description
  "P3 migration of cordis-timer.  The six helpers, the blocking wait and ticker
forms, the throttle/debounce SCHEDULED, and the disposed-context refusal are
unchanged in behavior.  What changed is ownership: the `cordis:defservice' tail,
the root-context mixin, and the per-caller `cordis:context-effect' registrations
become TIMER-SERVICE, a plain DEFINE-SERVICE class.  The registration context is a
constructor argument, every helper records its disposer on the service instead of
on a calling fiber, and ACTIVATE resets the lifetime while DEACTIVATE aborts it and
runs the registration list in reverse.  The conditions are re-homed in the native
package rather than imported from the source system.

The components load in the order PACKAGE, ERRORS, TIMER."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "timer"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.timer/tests"))))

(defsystem "eikonal.harness.native.timer/tests"
  :description "FiveAM suite for the native timer service"
  :depends-on ("eikonal.harness.native.timer"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "timer"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.timer/tests '#:run-tests)))
