;;;; package.lisp --- test package definition

(defpackage #:schemastery/tests
  (:use #:cl #:fiveam #:schemastery)
  (:export #:run-tests))
