;;;; package.lisp --- test package definition

(defpackage #:dsh.lsp.tool-lsp/tests
  (:use #:cl #:fiveam #:dsh.lsp.tool-lsp)
  (:import-from #:dsh.util.test-support #:refusal-of)
  (:export #:run-tests #:tool-lsp-suite))
