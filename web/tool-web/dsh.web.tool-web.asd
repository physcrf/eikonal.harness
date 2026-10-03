(defsystem "dsh.web.tool-web"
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
  :depends-on ("cordis"
               "schemastery"
               "plump"
               "dsh.llm.llm"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.web.web"
               "dsh.util.json"
               "dsh.util.values"
               "dsh.util.timeout")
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
  :in-order-to ((test-op (test-op "dsh.web.tool-web/tests"))))

(defsystem "dsh.web.tool-web/tests"
  :description "FiveAM test suite for the model-facing web tools port"
  :depends-on ("dsh.web.tool-web"
               "dsh.web.web"
               "dsh.web.web-fetch-http"
               "dsh.web.web-search-deepseek"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.core.scope"
               "dsh.util.json"
               "dsh.util.timeout"
               "dsh.util.values"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.web.tool-web/tests '#:run-tests)))