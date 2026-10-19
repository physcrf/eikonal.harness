;;;; package.lisp --- test package definition

(defpackage #:dsh.credentials.deepseek-account-platform/tests
  (:use #:cl #:fiveam #:dsh.credentials.deepseek-account-platform)
  (:export #:run-tests #:platform-suite))
