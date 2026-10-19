(defsystem "dsh.lsp.tool-lsp"
  :description "Common Lisp port of the LSP tool's arguments and rendering"
  :long-description
  "Port of @deepseek-ai/dsh-tool-lsp's pure half: the model's one-based arguments converted to the
seam's zero-based position, locations grouped and bounded twice, hover rendering, and the URI to
display-path rule.

Not ported (yet): the tool definition, the provider call, and the presentation view.

Components load in the order PACKAGE, RENDER."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "dsh.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "render"))))
  :in-order-to ((test-op (test-op "dsh.lsp.tool-lsp/tests"))))

(defsystem "dsh.lsp.tool-lsp/tests"
  :description "FiveAM test suite for the LSP tool rendering"
  :depends-on ("dsh.lsp.tool-lsp" "fiveam" "dsh.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.lsp.tool-lsp/tests '#:run-tests)))
