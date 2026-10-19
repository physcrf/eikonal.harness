(defsystem "dsh.web.web-search-exa"
  :description "Common Lisp port of the Exa web search provider"
  :long-description
  "Port of @deepseek-ai/dsh-web-search-exa from TypeScript to Common Lisp.

The plugin contributes an Exa-backed search provider to the `web' registry
without owning the service.  `POST /search' is called with highlight contents:
the first non-blank highlight becomes the snippet, `publishedDate' becomes
`publishedAt', entries without a snippet are dropped, and no generated answer is
reported because Exa returns none.  Every configuration member is optional; an
empty key makes the provider unavailable instead of failing the mount.

Components load in the order PACKAGE, PROVIDER, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.util.http"
               "dsh.util.json"
               "dsh.util.launch-environment"
               "dsh.web.web")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "provider")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.web.web-search-exa/tests"))))

(defsystem "dsh.web.web-search-exa/tests"
  :description "FiveAM test suite for the Exa search provider port"
  :depends-on ("dsh.web.web-search-exa"
               "dsh.web.web"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.web.web-search-exa/tests '#:run-tests)))
