;;;; package.lisp --- test package definition

(defpackage #:dsh.computer-use.computer-use/tests
  (:use #:cl #:fiveam #:dsh.computer-use.computer-use)
  (:export #:run-tests #:computer-use-suite))
