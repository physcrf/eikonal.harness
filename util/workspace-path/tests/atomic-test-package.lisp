;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.util.atomic-write/tests
  (:use #:cl #:fiveam #:eikonal.harness.util.atomic-write)
  (:export #:run-tests))
