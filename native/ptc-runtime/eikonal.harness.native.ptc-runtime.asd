(defsystem "eikonal.harness.native.ptc-runtime"
  :description "The PTC execution capability seam as a native service"
  :long-description
  "P3 migration of ptc-runtime/ptc-runtime.  The service definition for the seam
that runs one model-written program against host async bindings is re-homed in the
native package; the four exclusion tables every backend shares stay the legacy
objects, imported and re-exported below.  The `cordis:defservice' tail becomes
PTC-RUNTIME, a plain DEFINE-SERVICE class that is not a `cordis:service'.  The seam
has no service dependency of its own, so the constructor takes only the native
service's own name, and the class keeps the disposer list ACTIVATE resets and
DEACTIVATE runs in reverse.

The system names the legacy package on purpose: it is the bridged anchor for the
transition.  +PTC-RUNTIME-SERVICE-NAME+ and the four exclusion tables are imported
and re-exported, so the key a consumer resolves and the portable-identifier data
backends enforce are the same objects under both spellings.  The condition family
(PTC-RUNTIME-ERROR, UNIMPLEMENTED-OPERATION-ERROR) is imported and re-exported for
the same reason: a legacy provider still signals the legacy conditions and a
native consumer catches them through this package.  The nine protocol generic
functions are specialized on each other's classes at the end of INDEX.LISP in both
directions: a legacy provider (the row the tree still mounts) dispatches a native
consumer through the legacy generic, and a native provider dispatches a legacy
consumer through the native generic.  The bridge goes away with the legacy package.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.ptc-runtime.ptc-runtime")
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
