;;;; package.lisp --- test package definition

(defpackage #:dsh.util.closed-set/tests
  (:use #:cl #:fiveam #:dsh.util.closed-set)
  (:import-from #:dsh.util.test-support #:refusal-of)
  (:export #:run-tests #:closed-set-suite))
