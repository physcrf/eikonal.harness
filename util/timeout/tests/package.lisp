;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.util.timeout/tests
  (:use #:cl #:fiveam #:eikonal.harness.util.timeout)
  (:export #:run-tests))
