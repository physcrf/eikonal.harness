;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.fs-ssh/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.fs-ssh)
  (:export #:run-tests #:fs-ssh-suite))
