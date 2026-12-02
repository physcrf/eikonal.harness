;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.session-query/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.session-query)
  (:export #:run-tests #:session-query-suite))
