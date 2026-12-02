(defsystem "eikonal.harness.native.fs-observation"
  :description "The observed-state filesystem gate as a native service"
  :long-description
  "P3 migration of fs-observation-policy.  The gate, the owner seam, and the four
fs/* decisions are the policy's substance and are unchanged; what replaces the
cordis plugin is the service shape: the listener capability arrives as a
constructor argument, ACTIVATE registers the four decisions, DEACTIVATE calls
every disposer and clears the state.

The system names no cordis symbol; native.compat owns the capability's
translation."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.native.fs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "gate")
                             (:file "service"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.fs-observation/tests"))))

(defsystem "eikonal.harness.native.fs-observation/tests"
  :description "FiveAM suite for the native observed-state gate"
  :depends-on ("eikonal.harness.native.fs-observation"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs-observation/tests '#:run-tests)))
