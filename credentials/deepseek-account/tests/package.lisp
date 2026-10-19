;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.credentials.deepseek-account/tests
  (:use #:cl #:fiveam #:eikonal.harness.credentials.deepseek-account)
  (:export #:run-tests #:account-attempt-suite))
