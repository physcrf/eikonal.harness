;;;; package.lisp --- test package definition

(defpackage #:dsh.util.atomic-write/tests
  (:use #:cl #:fiveam #:dsh.util.atomic-write)
  (:export #:run-tests))
