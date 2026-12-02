;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.workspace/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.workspace)
  (:export #:run-tests #:workspace-suite))
