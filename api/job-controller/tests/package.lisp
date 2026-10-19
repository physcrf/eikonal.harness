;;;; package.lisp --- test package definition

(defpackage #:dsh.api.job-controller/tests
  (:use #:cl #:fiveam #:dsh.api.job-controller)
  (:export #:run-tests #:job-controller-suite))
