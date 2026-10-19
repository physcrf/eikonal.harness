;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.acp.acp/tests
  (:use #:cl #:fiveam #:eikonal.harness.acp.acp)
  (:import-from #:eikonal.harness.util.test-support #:refusal-of)
  (:export #:run-tests #:acp-suite))
