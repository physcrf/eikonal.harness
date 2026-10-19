;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.util.test-support/tests
  (:use #:cl #:fiveam #:eikonal.harness.util.test-support)
  (:export #:run-tests #:support-suite))
