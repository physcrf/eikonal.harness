;;;; package.lisp --- test package definition

(defpackage #:dsh.acp.acp/tests
  (:use #:cl #:fiveam #:dsh.acp.acp)
  (:import-from #:dsh.util.test-support #:refusal-of)
  (:export #:run-tests #:acp-suite))
