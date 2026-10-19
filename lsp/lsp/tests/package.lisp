;;;; package.lisp --- test package definition

(defpackage #:dsh.lsp.lsp/tests
  (:use #:cl #:fiveam #:dsh.lsp.lsp)
  (:export #:run-tests #:lsp-suite))
