;;;; package.lisp --- test package

(defpackage #:cordis-timer/tests
  (:use #:cl #:fiveam #:cordis-timer)
  (:export #:run-tests #:timer-suite))
