;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.session-query.session-query/tests
  (:use #:cl #:fiveam #:eikonal.harness.session-query.session-query)
  (:export #:run-tests #:session-query-suite))
