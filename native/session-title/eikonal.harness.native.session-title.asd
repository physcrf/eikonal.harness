(defsystem "eikonal.harness.native.session-title"
  :description "The log-backed session-title service as a native service"
  :long-description
  "Port of session/session-title.  The normalization, the pure fold, the
provider vocabulary, the two projection units, and the scheduling/supersession
semantics are unchanged; the session store, the projection registry, the optional
agent registry, the registration context, the two listener capabilities, and the
host's warning sink become constructor arguments, and the plugin tail becomes a
native service whose activate keeps every disposer and whose deactivate runs them
in reverse.

The legacy package is retired.  The service key, the projection keys, the
conditions, the configuration schema, and every operation live here, so no
consumer imports the legacy package and no compatibility methods remain.

The components load in the order PACKAGE, ERRORS, NORMALIZE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               "alexandria"
               "eikonal.harness.native.host"
               "cl-ppcre"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "normalize")
                             (:file "index")
                             (:file "first-prompt-package")
                             (:file "first-prompt-errors")
                             (:file "first-prompt-llm-policy")
                             (:file "first-prompt-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-title/tests"))))

(defsystem "eikonal.harness.native.session-title/tests"
  :description "FiveAM suite for the native session-title service"
  :depends-on (
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.session-title"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.session"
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
                             (:file "suite")
                             (:file "first-prompt-test-package")
                             (:file "first-prompt-test-suite")
                             (:file "first-prompt-test-shared-policy"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-title/tests '#:run-tests)))
