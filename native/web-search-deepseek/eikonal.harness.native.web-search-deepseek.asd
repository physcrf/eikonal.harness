(defsystem "eikonal.harness.native.web-search-deepseek"
  :description "The DeepSeek-backed web search provider as a native service"
  :long-description
  "P3 migration of web/web-search-deepseek.  The Anthropic-compatible Messages
request, the credential resolution, the response mapping, and the endpoint
guidance are unchanged; the provider is still a WEB-SEARCH-PROVIDER subclass, so
the seam's protocol functions are unchanged and a consumer keeps importing
exactly what it imported before.

The plugin tail becomes a native service: the registration context, the web seam
instance, the HTTP transport capability, the optional credentials store and agent
registry, and the row's configuration are constructor arguments.  ACTIVATE
validates the configuration, builds the provider, registers it with the seam, and
keeps the registration's disposer; DEACTIVATE withdraws it in reverse.

The settings section is not installed: SETTINGS-INSTALL-SECTION is a context
effect on the registering fiber and answers no disposer a native service could
keep, so this port keeps the schema and the per-search option projection but
leaves the section to the composition.  The module's namespace constant is
retained for a surface that renders it.

The components load in the order PACKAGE, PROVIDER, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.web"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.http"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.launch-environment"
               "eikonal.harness.native.credentials"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "provider")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.web-search-deepseek/tests"))))

(defsystem "eikonal.harness.native.web-search-deepseek/tests"
  :description "FiveAM suite for the native DeepSeek web search provider"
  :depends-on ("eikonal.harness.test-support.web-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.web-search-deepseek"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.web"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.launch-environment"
               "eikonal.harness.native.llm"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.web-search-deepseek/tests '#:run-tests)))
