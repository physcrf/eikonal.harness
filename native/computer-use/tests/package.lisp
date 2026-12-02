;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.computer-use/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.computer-use)
  (:export #:run-tests #:computer-use-suite))
