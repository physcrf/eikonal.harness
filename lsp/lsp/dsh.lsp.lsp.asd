(defsystem "dsh.lsp.lsp"
  :description "Common Lisp port of the LSP provider registry"
  :long-description
  "Port of @deepseek-ai/dsh-lsp's routing half: the final-extension key, the provider
registration rules and their all-or-nothing commit, and the route lookup.

Not ported (yet): the query surface, the provider implementations, and the stdio transport.

Components load in the order PACKAGE, REGISTRY."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "registry"))))
  :in-order-to ((test-op (test-op "dsh.lsp.lsp/tests"))))

(defsystem "dsh.lsp.lsp/tests"
  :description "FiveAM test suite for the LSP provider registry"
  :depends-on ("dsh.lsp.lsp" "fiveam" "dsh.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.lsp.lsp/tests '#:run-tests)))
