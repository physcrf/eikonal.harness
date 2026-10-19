;;;; package.lisp --- test package definition

(defpackage #:dsh.util.buffer/tests
  (:use #:cl #:fiveam #:dsh.util.buffer)
  (:export #:run-tests #:buffer-suite))
