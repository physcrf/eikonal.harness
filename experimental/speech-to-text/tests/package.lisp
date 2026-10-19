;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.speech-to-text/tests
  (:use #:cl #:fiveam #:eikonal.harness.experimental.speech-to-text)
  (:export #:run-tests #:speech-suite))
