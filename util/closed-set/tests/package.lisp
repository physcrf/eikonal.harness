;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.util.closed-set/tests
  (:use #:cl #:fiveam #:eikonal.harness.util.closed-set)
  (:import-from #:eikonal.harness.util.test-support #:refusal-of)
  (:export #:run-tests #:closed-set-suite))
