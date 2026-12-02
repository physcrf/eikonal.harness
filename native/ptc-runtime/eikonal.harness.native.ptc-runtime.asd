(defsystem "eikonal.harness.native.ptc-runtime"
  :description "The PTC execution capability seam as a native service"
  :long-description
  "P3 migration of ptc-runtime/ptc-runtime, completed by retiring the source
system.  The service definition for the seam that runs one model-written program
against host async bindings is re-homed in the native package.  The
`cordis:defservice' tail becomes PTC-RUNTIME, a plain DEFINE-SERVICE class that is
not a `cordis:service'.  The seam has no service dependency of its own, so the
constructor takes only the native service's own name, and the class keeps the
disposer list ACTIVATE resets and DEACTIVATE runs in reverse.

Everything the source module published is owned here: the service key
(+PTC-RUNTIME-SERVICE-NAME+), the four exclusion tables and their predicates, the
condition family (PTC-RUNTIME-ERROR, UNIMPLEMENTED-OPERATION-ERROR), and the nine
protocol generic functions.  There is no remaining bridge or anchor system: every
consumer imports these names from this package.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cl-ppcre"
               "eikonal.harness.native.service")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.ptc-runtime/tests"))))

(defsystem "eikonal.harness.native.ptc-runtime/tests"
  :description "FiveAM test suite for the native PTC execution seam"
  :depends-on ("eikonal.harness.native.ptc-runtime"
               "eikonal.harness.test-support.ptc-runtime-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "cordis"
               "uiop"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "reserved")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.ptc-runtime/tests
                          '#:run-tests)))
