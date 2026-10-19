;;;; package.lisp --- test package definition

(defpackage #:dsh.lsp.lsp-stdio/tests
  (:use #:cl #:fiveam #:dsh.lsp.lsp-stdio)
  (:export #:run-tests #:lsp-stdio-suite))
