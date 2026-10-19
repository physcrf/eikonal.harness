;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.credentials.deepseek-account-platform/tests
  (:use #:cl #:fiveam #:eikonal.harness.credentials.deepseek-account-platform)
  (:export #:run-tests #:platform-suite))
