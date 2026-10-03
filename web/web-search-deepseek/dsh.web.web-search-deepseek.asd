(defsystem "dsh.web.web-search-deepseek"
  :description "Common Lisp port of the harness DeepSeek-backed web search provider"
  :long-description
  "Port of @deepseek-ai/dsh-web-search-deepseek from TypeScript to Common Lisp.

Registers a DeepSeek-backed provider in `ctx.web' that calls the
Anthropic-compatible Messages API with the native `web_search_20250305' server
tool.  The provider reuses DEEPSEEK_API_KEY but not DEEPSEEK_BASE_URL; auxiliary
search has its own endpoint configuration.

See src/provider.lisp for the deviations, chief among them the JSON plist model
standing in for the original's parsed wire objects, the synchronous provider, and
DSH.UTIL.HTTP standing in for the platform's `fetch'."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.web.web"
               "dsh.util.json"
               "dsh.util.http"
               "dsh.util.timeout"
               "dsh.util.launch-environment"
               "dsh.credentials.credentials"
               "dsh.settings.settings"
               "dsh.core.agent"
               "dsh.core.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "provider")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.web.web-search-deepseek/tests"))))

(defsystem "dsh.web.web-search-deepseek/tests"
  :description "FiveAM test suite for the DeepSeek web search provider port"
  :depends-on ("dsh.web.web-search-deepseek"
               "dsh.web.web"
               "dsh.util.timeout"
               "dsh.util.launch-environment"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.web.web-search-deepseek/tests '#:run-tests)))