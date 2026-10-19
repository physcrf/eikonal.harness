;;;; package.lisp --- test package definition

(defpackage #:dsh.util.test-support/tests
  (:use #:cl #:fiveam #:dsh.util.test-support)
  (:export #:run-tests #:support-suite))
