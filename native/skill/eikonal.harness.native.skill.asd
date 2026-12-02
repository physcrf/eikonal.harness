(defsystem "eikonal.harness.native.skill"
  :description "The agent skill provider registry seam as a native service"
  :long-description
  "P3 migration of skill/skill.  The name grammar, the invocation policy, the
resource-base projections, provider admission, the scoped layer merge, the
revision/retry catalog cache, cancellation, and the model-facing rendering are
unchanged; the `cordis:defservice' tail becomes SKILL-REGISTRY, a plain
DEFINE-SERVICE class that is not a `cordis:service'.  The registration context
and the configuration arrive as constructor arguments, ACTIVATE resets the
disposer list, and DEACTIVATE runs it in reverse.

The system owns everything the module publishes: +SKILLS-SERVICE-NAME+,
+BUNDLED-SKILL-RANK+, the whole record family (summary, candidate, definition,
provider control, observation, catalog snapshot), the provider protocol, and every
refusal.  No legacy skill package is named.  The registry operations are generic
so a consumer can specialize its own implementation; this system specializes the
ported one.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cl-ppcre"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.skill/tests"))))

(defsystem "eikonal.harness.native.skill/tests"
  :description "FiveAM test suite for the native agent skill provider registry"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.skill"
               "eikonal.harness.test-support.skill-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry")
                             (:file "rendering"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.skill/tests '#:run-tests)))
