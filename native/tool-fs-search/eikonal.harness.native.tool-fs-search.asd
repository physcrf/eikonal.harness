(defsystem "eikonal.harness.native.tool-fs-search"
  :description "The model-facing glob and grep discovery tools as a native service"
  :long-description
  "P3 migration of fs/tool-fs-search.  The `glob' and `grep' tool definitions,
their schemas, argument validation, fixed argv construction, `rg --json' parsing,
result retention, cross-top-level sampling, formatted-result spill, and the search
card presentation are unchanged; the tool registry, the prompt registry, the
subprocess provider, and the optional spill store are constructor-injected instead
of resolved from the context, and the plugin tail becomes a native service whose
activate keeps every disposer and whose deactivate withdraws them in reverse.

One external dependency is handled by repository convention (LOG.MD §4.3):
upstream spawns the ripgrep binary bundled inside `@vscode/ripgrep', while this
port drives the system's own `rg' resolved from PATH through the injected
subprocess seam.  A deployment without `rg' fails with a condition naming the
binary; see src/search-core.lisp's header for the full record.

The components load in the order PACKAGE, ERRORS, DIRECT-CALL, SEARCH-CORE,
PRESENTATION, GLOB, GREP, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.output-retention"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.spill")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "direct-call")
                             (:file "search-core")
                             (:file "presentation")
                             (:file "glob")
                             (:file "grep")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-fs-search/tests"))))

(defsystem "eikonal.harness.native.tool-fs-search/tests"
  :description "FiveAM test suite for the native filesystem discovery tools"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.tool-fs-search"
               "eikonal.harness.native.tool-executor"

               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.test-support.subprocess-testkit"
               "eikonal.harness.native.spill"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "presentation")
                             (:file "tools")
                             (:file "load-path")
                             (:file "integration"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-fs-search/tests '#:run-tests)))
