;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.util.buffer/tests
  (:use #:cl #:fiveam #:eikonal.harness.util.buffer)
  (:export #:run-tests #:buffer-suite))
