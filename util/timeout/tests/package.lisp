;;;; package.lisp --- test package definition

(defpackage #:dsh.util.timeout/tests
  (:use #:cl #:fiveam #:dsh.util.timeout)
  (:export #:run-tests))
