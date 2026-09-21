;;;; package.lisp --- test package

(defpackage #:dsh.fs.fs-observation-policy/tests
  (:use #:cl #:fiveam #:dsh.fs.fs #:dsh.fs.fs-observation-policy)
  (:export #:run-tests))
