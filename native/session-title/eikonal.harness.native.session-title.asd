(defsystem "eikonal.harness.native.session-title"
  :description "The log-backed session-title service as a native service"
  :long-description
  "P3 migration of session/session-title.  The normalization, the pure fold, the
provider vocabulary, the two projection units, and the scheduling/supersession
semantics are unchanged; the session store, the projection registry, the optional
agent registry, the registration context, the two listener capabilities, and the
host's warning sink become constructor arguments, and the plugin tail becomes a
native service whose activate keeps every disposer and whose deactivate runs them
in reverse.

The legacy package stays loaded: the native class specializes the ten generic slot
accessors and SERVICE-CTX the legacy plain functions read, so a consumer still
importing the legacy operations keeps working while the tree row is swapped, and
the shared service-name constant is imported rather than respelled.

The components load in the order PACKAGE, ERRORS, NORMALIZE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               "alexandria"
               "cordis"
               "cl-ppcre"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.session.session-title")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "normalize")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-title/tests"))))

(defsystem "eikonal.harness.native.session-title/tests"
  :description "FiveAM suite for the native session-title service"
  :depends-on (
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.session-title"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-title/tests '#:run-tests)))
