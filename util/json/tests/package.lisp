;;;; package.lisp --- test package

(defpackage #:dsh.util.json/tests
  (:use #:cl #:fiveam #:dsh.util.json)
  (:export #:run-tests))
