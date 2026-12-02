;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.deepseek-account-platform/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.deepseek-account-platform)
  (:export #:run-tests #:platform-suite))
