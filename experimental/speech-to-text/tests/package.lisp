;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.speech-to-text/tests
  (:use #:cl #:fiveam #:dsh.experimental.speech-to-text)
  (:export #:run-tests #:speech-suite))
