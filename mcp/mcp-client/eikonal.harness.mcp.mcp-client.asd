(defsystem "eikonal.harness.mcp.mcp-client"
  :description "Common Lisp port of the MCP client's naming and policy decisions"
  :long-description
  "Port of @deepseek-ai/dsh-mcp-client's provider-independent half: the public tool-name
contract, the tool-list plan and its refusals, the reconnect policy, and the instruction
budget.

Not ported (yet): the transports, the JSON-RPC client, the connection lifecycle, and the
Cordis bridge.

Components load in the order PACKAGE, TOOLS, CONTENT, CONNECTION, CONFIG, PROTOCOL, TOOL-CALL."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "cl-ppcre" "eikonal.harness.util.crypto" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "tools")
                             (:file "content")
                             (:file "config")
                             (:file "protocol")
                             (:file "tool-call")
                             (:file "connection"))))
  :in-order-to ((test-op (test-op "eikonal.harness.mcp.mcp-client/tests"))))

(defsystem "eikonal.harness.mcp.mcp-client/tests"
  :description "FiveAM test suite for the MCP client decisions"
  :depends-on ("eikonal.harness.mcp.mcp-client" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "content")
                             (:file "config")
                             (:file "protocol")
                             (:file "tool-call"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.mcp.mcp-client/tests '#:run-tests)))
