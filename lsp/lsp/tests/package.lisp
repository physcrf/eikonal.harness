;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.lsp.lsp/tests
  (:use #:cl #:fiveam #:eikonal.harness.lsp.lsp)
  (:export #:run-tests #:lsp-suite))
