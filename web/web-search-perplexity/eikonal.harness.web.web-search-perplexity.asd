(defsystem "eikonal.harness.web.web-search-perplexity"
  :description "Common Lisp port of the Perplexity web search provider"
  :long-description
  "Port of @deepseek-ai/dsh-web-search-perplexity from TypeScript to Common Lisp.

The plugin contributes a search provider to the `web' registry without owning the
service.  It calls Perplexity's OpenAI-compatible chat-completions endpoint: the
generated answer becomes `content', sources prefer structured `search_results[]'
and fall back to URL-only `citations[]'.  The wire format and HTTP client are
provider-private and do not go through `llm'.  Every configuration member is
optional; an empty key makes the provider unavailable instead of failing the mount.

Components load in the order PACKAGE, PROVIDER, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "eikonal.harness.util.http"
               "eikonal.harness.util.json"
               "eikonal.harness.util.launch-environment"
               "eikonal.harness.web.web")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "provider")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.web.web-search-perplexity/tests"))))

(defsystem "eikonal.harness.web.web-search-perplexity/tests"
  :description "FiveAM test suite for the Perplexity search provider port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.web.web-search-perplexity"
               "eikonal.harness.web.web"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.web.web-search-perplexity/tests '#:run-tests)))
