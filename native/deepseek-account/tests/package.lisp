;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.deepseek-account/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.deepseek-account)
  (:export #:run-tests #:account-attempt-suite))
