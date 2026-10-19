;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.api.job-controller/tests
  (:use #:cl #:fiveam #:eikonal.harness.api.job-controller)
  (:export #:run-tests #:job-controller-suite))
