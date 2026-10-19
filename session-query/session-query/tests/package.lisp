;;;; package.lisp --- test package definition

(defpackage #:dsh.session-query.session-query/tests
  (:use #:cl #:fiveam #:dsh.session-query.session-query)
  (:export #:run-tests #:session-query-suite))
