(defsystem "eikonal.harness.native.user-questions"
  :description "The user-questions capability seam as a native service"
  :long-description
  "P3 migration of interaction/user-questions.  The request validation, the live
caller boundary, the scoped answerer waterfall, and the foreground timed wait are
unchanged; the registration context and the live agent registry are
constructor-injected instead of resolved from the context, and the plugin tail
becomes a native service whose activate keeps every disposer and whose deactivate
runs them in reverse.

The legacy package stays loaded: the native package imports and re-exports the
shared service-name constant, and specializes the legacy `waits' accessor and the
framework's SERVICE-CTX on the native class so a consumer still importing the
legacy ask functions keeps working while the tree row is swapped.  HOST-SERVICE
resolves the registry instance a row passes to the constructor.

The components load in the order PACKAGE, ERRORS, TIMED, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.interaction.user-questions")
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
               "eikonal.harness.core.session"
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
