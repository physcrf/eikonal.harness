(defsystem "eikonal.harness.native.user-questions"
  :description "The user-questions capability seam as a native service"
  :long-description
  "The request validation, the live caller boundary, the scoped answerer
waterfall, and the foreground timed wait are unchanged; the registration context
and the live agent registry are constructor-injected instead of resolved from the
context, and the plugin tail is a native service whose activate keeps every
disposer and whose deactivate runs them in reverse.

The service-name constant, the request and answer shapes, the failure family, and
the waits accessors live in this system.  HOST-SERVICE resolves the registry
instance a row passes to the constructor.

The components load in the order PACKAGE, ERRORS, TIMED, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "timed")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.user-questions/tests"))))

(defsystem "eikonal.harness.native.user-questions/tests"
  :description "FiveAM suite for the native user-questions service"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.user-questions"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "timed")
                             (:file "user-questions"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.user-questions/tests '#:run-tests)))
