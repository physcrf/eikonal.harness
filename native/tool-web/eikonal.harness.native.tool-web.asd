(defsystem "eikonal.harness.native.tool-web"
  :description "The model-facing web_search and web_fetch tools as a native service"
  :long-description
  "P3 migration of web/tool-web.  The two tool definitions, their argument
validation, prompt guidance, limits, presentation, and the HTML-to-Markdown
conversion are unchanged; the tool registry, the web seam, and the prompt
registry are constructor-injected instead of resolved from the context, and the
plugin tail becomes a native service whose activate keeps every disposer and
whose deactivate withdraws them in reverse.

The components load in the order PACKAGE, ERRORS, TRUST, HTML-TO-MARKDOWN,
SEARCH, FETCH, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "plump"
               "eikonal.harness.native.service"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.web"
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-web/tests"))))

(defsystem "eikonal.harness.native.tool-web/tests"
  :description "FiveAM test suite for the native model-facing web tools"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.web-testkit"
               "eikonal.harness.native.tool-web"
               "eikonal.harness.native.compat"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.web"
               "eikonal.harness.native.web-fetch-http"
               "eikonal.harness.native.web-search-deepseek"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-web/tests '#:run-tests)))
