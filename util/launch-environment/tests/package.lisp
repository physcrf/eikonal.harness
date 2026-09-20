;;;; package.lisp --- test package

(defpackage #:dsh.util.launch-environment/tests
  (:use #:cl #:fiveam #:dsh.util.launch-environment)
  (:export #:run-tests))
