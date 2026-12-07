;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.workspace-changes/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.workspace-changes)
  (:export #:run-tests #:workspace-changes-suite))
