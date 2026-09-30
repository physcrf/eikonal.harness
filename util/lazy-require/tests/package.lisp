;;;; package.lisp --- test package

(defpackage #:dsh.util.lazy-require/tests
  (:use #:cl #:fiveam #:dsh.util.lazy-require)
  (:export #:run-tests))
