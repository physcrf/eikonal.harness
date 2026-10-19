;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.computer-use.computer-use/tests
  (:use #:cl #:fiveam #:eikonal.harness.computer-use.computer-use)
  (:export #:run-tests #:computer-use-suite))
