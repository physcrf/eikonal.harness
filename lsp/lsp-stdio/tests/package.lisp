;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.lsp.lsp-stdio/tests
  (:use #:cl #:fiveam #:eikonal.harness.lsp.lsp-stdio)
  (:export #:run-tests #:lsp-stdio-suite))
