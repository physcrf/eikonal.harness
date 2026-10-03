;;;; package.lisp --- test package

(defpackage #:dsh.boot.standard-driver/tests
  (:use #:cl #:fiveam #:dsh.boot.standard-driver)
  (:export #:run-tests))
