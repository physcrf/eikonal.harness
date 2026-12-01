(defsystem "eikonal.harness.fs.tool-fs-search"
  :description "Common Lisp port of the harness filesystem discovery tools (glob, grep)"
  :long-description
  "Port of @deepseek-ai/dsh-tool-fs-search from TypeScript to Common Lisp.

The model-facing `glob' and `grep' discovery tools over a ripgrep binary.  Both run
as ordinary foreground spawns through the `ctx.subprocess' seam with a fixed argv
vector (never `ctx.shell', never a background task); this package owns the
model-facing schemas, argument validation, argv construction, result parsing,
retention, formatted-result spill, and the search-card projection.  The tools
inject `tools', `systemPrompt', and `subprocess', and read `spillStore'
opportunistically because formatted-result spill is optional.

One external dependency is handled by repository convention (LOG.MD §4.3): upstream
spawns the ripgrep binary bundled inside `@vscode/ripgrep', while this port drives
the system's own `rg' resolved from PATH through the existing subprocess seam.  A
deployment without `rg' fails with a condition naming the binary; see
src/search-core.lisp's header for the full record.

The components load in the order PACKAGE, ERRORS, DIRECT-CALL, SEARCH-CORE,
PRESENTATION, GLOB, GREP, INDEX.  ERRORS holds the search refusal family; DIRECT-CALL
is the shared top-level-call gate both tools' post-policy uses; SEARCH-CORE the
spawn helper, retention, and spill handoff; PRESENTATION the result card;
GLOB and GREP the two tool definitions; INDEX the plugin."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.util.output-retention"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.timeout"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.spill.spill")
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
  :in-order-to ((test-op (test-op "eikonal.harness.fs.tool-fs-search/tests"))))

(defsystem "eikonal.harness.fs.tool-fs-search/tests"
  :description "FiveAM test suite for the filesystem discovery tool port"
  :depends-on ("eikonal.harness.native.tool-executor"
               "eikonal.harness.native.compat" "eikonal.harness.fs.tool-fs-search"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.subprocess.subprocess-local"
               "eikonal.harness.spill.spill"
               "eikonal.harness.llm.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "cordis"
               "schemastery"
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
             (symbol-call '#:eikonal.harness.fs.tool-fs-search/tests '#:run-tests)))
