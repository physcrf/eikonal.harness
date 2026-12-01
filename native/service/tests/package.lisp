;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.service/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.service)
  (:export #:run-tests))
