;;;; package.lisp --- test package

(defpackage #:cordis-loader/tests
  (:use #:cl #:fiveam #:cordis-loader)
  (:export #:run-tests #:loader-suite))
