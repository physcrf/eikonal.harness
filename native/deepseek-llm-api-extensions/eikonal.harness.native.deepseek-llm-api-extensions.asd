(defsystem "eikonal.harness.native.deepseek-llm-api-extensions"
  :description "The DeepSeek top-level request-field registry as a native service"
  :long-description
  "P3 migration of llm/deepseek-llm-api-extensions.  The provider registry, the
detached field values, and the joint acceptance transaction are unchanged; the
plugin tail becomes a native service whose ACTIVATE keeps the disposers it owns
and whose DEACTIVATE runs them in reverse.  The plugin class, the service key, and
the refusal family are re-homed in this package: the key is a symbol of this
package that the adapter's `:provide' mapping publishes, and the conditions are
defined here rather than shared with the legacy system, which the row swap
retires.

The public entry points keep the source's context-first shapes.  A context is
resolved through NATIVE.COMPAT's HOST-SERVICE, and a native consumer may also hand
the service instance itself, which is how a composition-constructed object
travels without a lookup.

The components load in the order PACKAGE, ERRORS, API-EXTENSIONS."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "cordis"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "api-extensions"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.deepseek-llm-api-extensions/tests"))))

(defsystem "eikonal.harness.native.deepseek-llm-api-extensions/tests"
  :description "FiveAM suite for the native DeepSeek request-field registry"
  :depends-on ("eikonal.harness.native.deepseek-llm-api-extensions"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.deepseek-llm-api-extensions/tests '#:run-tests)))
