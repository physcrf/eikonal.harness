(defsystem "eikonal.harness.lsp.lsp-stdio"
  :description "Common Lisp port of the LSP stdio framing and capability negotiation"
  :long-description
  "Port of @deepseek-ai/dsh-lsp-stdio's pure half: the Content-Length framing with its two
bounds, and the capability questions a query asks before it is sent.

Not ported (yet): the connection lifecycle, the host, the instance, and the abort plumbing.

Components load in the order PACKAGE, FRAMING, TRANSLATE, RESULTS."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "eikonal.harness.util.json" "eikonal.harness.util.buffer" "eikonal.harness.util.closed-set")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "framing")
                             (:file "translate")
                             (:file "results"))))
  :in-order-to ((test-op (test-op "eikonal.harness.lsp.lsp-stdio/tests"))))

(defsystem "eikonal.harness.lsp.lsp-stdio/tests"
  :description "FiveAM test suite for the LSP stdio framing"
  :depends-on ("eikonal.harness.lsp.lsp-stdio" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "results"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.lsp.lsp-stdio/tests '#:run-tests)))
