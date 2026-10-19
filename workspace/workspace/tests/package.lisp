;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.workspace.workspace/tests
  (:use #:cl #:fiveam #:eikonal.harness.workspace.workspace)
  (:export #:run-tests #:workspace-suite))
