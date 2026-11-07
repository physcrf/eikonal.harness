;;;; package.lisp --- test package

(defpackage #:cordis/tests
  (:use #:cl #:fiveam #:cordis)
  (:export #:run-tests #:cordis-suite))
