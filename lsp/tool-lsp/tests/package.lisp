;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.lsp.tool-lsp/tests
  (:use #:cl #:fiveam #:eikonal.harness.lsp.tool-lsp)
  (:import-from #:eikonal.harness.util.test-support #:refusal-of)
  (:export #:run-tests #:tool-lsp-suite))
