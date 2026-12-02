(defsystem "eikonal.harness.native.mcp-resources"
  :description "Scoped MCP resource providers and their shared tools as a native service"
  :long-description
  "P3 migration of mcp/mcp-resources.  The scoped server layers, the
caller-visible resolution, the three model-facing resource tools, and the
binary-aware result projection are unchanged; the tool registry and the optional
prompt registry are constructor arguments instead of services resolved from the
context, and the plugin tail becomes a native service whose ACTIVATE registers
the prompt section and whose DEACTIVATE withdraws every kept disposer in
reverse.

The shared tools still install on a scope's first provider and withdraw on its
last, and their disposers join the service's kept list so unloading the service
withdraws them too.  The source package remains in place; this system is the
migrated copy.

The components load in the order PACKAGE, ERRORS, EFFECT, RENDER, TOOLS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "effect")
                             (:file "render")
                             (:file "tools")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.mcp-resources/tests"))))

(defsystem "eikonal.harness.native.mcp-resources/tests"
  :description "FiveAM suite for the native scoped MCP resource tools"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.mcp-resources"
               "eikonal.harness.native.compat"
               "cordis"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.values"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.mcp-resources/tests '#:run-tests)))
