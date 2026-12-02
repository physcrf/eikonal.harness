;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.ssh-helper-runtime/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.ssh-helper-runtime)
  (:export #:run-tests #:helper-runtime-suite))
