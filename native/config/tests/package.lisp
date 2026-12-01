;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.config/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.config)
  (:export #:run-tests))
