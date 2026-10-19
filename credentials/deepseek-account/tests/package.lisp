;;;; package.lisp --- test package definition

(defpackage #:dsh.credentials.deepseek-account/tests
  (:use #:cl #:fiveam #:dsh.credentials.deepseek-account)
  (:export #:run-tests #:account-attempt-suite))
