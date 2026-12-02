(defsystem "eikonal.harness.native.session-title-first-prompt-llm"
  :description "The first-prompt title provider as a native service"
  :long-description
  "P3 migration of session/session-title-first-prompt-llm.  The provider and its
message selector are unchanged; the shared registration's disposer is retained by
the service and withdrawn on deactivate.

The shared model-backed title policy that used to be
`session/session-title-llm' lives here now, in LLM-POLICY.LISP, because this
provider was its only consumer.  Its exported names keep their original spelling.

The components load in the order PACKAGE, ERRORS, LLM-POLICY, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               "alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session-title"
               "eikonal.harness.native.session"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "llm-policy")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-title-first-prompt-llm/tests"))))

(defsystem "eikonal.harness.native.session-title-first-prompt-llm/tests"
  :description "FiveAM suite for the native first-prompt title provider"
  :depends-on (
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.session-title-first-prompt-llm"
               "eikonal.harness.native.session-title"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "shared-policy"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-title-first-prompt-llm/tests '#:run-tests)))
