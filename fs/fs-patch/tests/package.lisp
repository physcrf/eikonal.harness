;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.fs.fs-patch/tests
  (:use #:cl #:fiveam #:eikonal.harness.fs.fs-patch)
  (:export #:run-tests #:fs-patch-suite))
