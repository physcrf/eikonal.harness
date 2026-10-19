;;;; package.lisp --- test package definition

(defpackage #:dsh.api.account-controller/tests
  (:use #:cl #:fiveam #:dsh.api.account-controller)
  (:export #:run-tests #:account-controller-suite))
