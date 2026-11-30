(defsystem "eikonal.harness.web.web-search-deepseek"
  :description "Common Lisp port of the harness DeepSeek-backed web search provider"
  :long-description
  "Port of @deepseek-ai/dsh-web-search-deepseek from TypeScript to Common Lisp.

Registers a DeepSeek-backed provider in `ctx.web' that calls the
Anthropic-compatible Messages API with the native `web_search_20250305' server
tool.  The provider reuses DEEPSEEK_API_KEY but not DEEPSEEK_BASE_URL; auxiliary
search has its own endpoint configuration.

See src/provider.lisp for the deviations, chief among them the JSON plist model
standing in for the original's parsed wire objects, the synchronous provider, and
EIKONAL.HARNESS.UTIL.HTTP standing in for the platform's `fetch'."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.web.web"
               "eikonal.harness.util.json"
               "eikonal.harness.util.http"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.launch-environment"
               "eikonal.harness.credentials.credentials"
               "eikonal.harness.settings.settings"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "provider")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.web.web-search-deepseek/tests"))))

(defsystem "eikonal.harness.web.web-search-deepseek/tests"
  :description "FiveAM test suite for the DeepSeek web search provider port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.web.web-search-deepseek"
               "eikonal.harness.web.web"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.launch-environment"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.web.web-search-deepseek/tests '#:run-tests)))
