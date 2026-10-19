(defsystem "dsh.acp.acp"
  :description "Common Lisp port of the ACP bridge's prompt content and stop reasons"
  :long-description
  "Port of @deepseek-ai/dsh-acp's pure translation: the turn ending to ACP stop reason mapping, and
an untrusted client prompt validated into ordered core content with coalesced text and in-order
images.

Not ported (yet): the connection, the session bridge, the MCP bridging, the model control, and the
attachment saving.

Components load in the order PACKAGE, CONTENT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "dsh.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "content"))))
  :in-order-to ((test-op (test-op "dsh.acp.acp/tests"))))

(defsystem "dsh.acp.acp/tests"
  :description "FiveAM test suite for the ACP prompt content"
  :depends-on ("dsh.acp.acp" "fiveam" "dsh.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.acp.acp/tests '#:run-tests)))
