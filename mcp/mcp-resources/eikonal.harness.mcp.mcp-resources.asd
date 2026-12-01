(defsystem "eikonal.harness.mcp.mcp-resources"
  :description "Common Lisp port of the harness scoped MCP resource tools"
  :long-description
  "Port of @deepseek-ai/dsh-mcp-resources from TypeScript to Common Lisp.

Scoped MCP resource discovery and reading through shared model tools: the
`mcpResources' service owns one layer of configured servers per scope, resolves a
caller-visible server before any network work, and exposes three model-facing
tools (LIST_MCP_RESOURCES, LIST_MCP_RESOURCE_TEMPLATES, READ_MCP_RESOURCE) while
that scope has at least one provider.  Resource results render as attributed text
with binary payloads described rather than embedded, so raw bytes stay available
to programmatic callers without entering model history.

See src/index.lisp for the deviations, chief among them the service being a
DEFSERVICE whose optional prompt dependency is a CONTEXT-INJECT child, a provider
being a function rather than an object with a `request' member, and registration
taking the caller's context explicitly because this port has no traceable proxy.

The components load in upstream's own order PACKAGE, ERRORS, EFFECT, RENDER,
TOOLS, INDEX, with EFFECT carrying this port's composite-effect helper.  The
original's `resources.spec.ts' drives three presentation modes through a PTC
runtime stand-in; the PTC cases are not ported (see tests/suite.lisp's header)."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.tools"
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
  :in-order-to ((test-op (test-op "eikonal.harness.mcp.mcp-resources/tests"))))

(defsystem "eikonal.harness.mcp.mcp-resources/tests"
  :description "FiveAM test suite for the scoped MCP resource tools port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.mcp.mcp-resources"
               "cordis"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.core.tools"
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
             (symbol-call '#:eikonal.harness.mcp.mcp-resources/tests '#:run-tests)))
