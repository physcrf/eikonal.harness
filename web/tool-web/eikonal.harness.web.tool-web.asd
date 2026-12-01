(defsystem "eikonal.harness.web.tool-web"
  :description "Common Lisp port of the harness model-facing web_search and web_fetch tools"
  :long-description
  "Port of @deepseek-ai/dsh-tool-web from TypeScript to Common Lisp.

Registers the model-facing `web_search' and `web_fetch' tools over the `ctx.web'
seam, with their argument schemas, validation, prompt guidance, limits,
presentation, and the HTML-to-Markdown conversion `web_fetch' applies.

See src/html-to-markdown.lisp for the deviations, chief among them the PLUMP
DOM standing in for turndown's bundled domino, and src/search.lisp and
src/fetch.lisp for the synchronous execution standing in for the original's
promises."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "plump"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.web.web"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "trust")
                             (:file "html-to-markdown")
                             (:file "search")
                             (:file "fetch")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.web.tool-web/tests"))))

(defsystem "eikonal.harness.web.tool-web/tests"
  :description "FiveAM test suite for the model-facing web tools port"
  :depends-on ("eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.native.tool-executor" "eikonal.harness.util.test-support"
               "eikonal.harness.web.tool-web"
               "eikonal.harness.web.web"
               "eikonal.harness.web.web-fetch-http"
               "eikonal.harness.web.web-search-deepseek"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.web.tool-web/tests '#:run-tests)))
