;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.deliverables.workspace-changes/tests
  (:use #:cl #:fiveam #:eikonal.harness.deliverables.workspace-changes)
  (:export #:run-tests #:workspace-changes-suite))
