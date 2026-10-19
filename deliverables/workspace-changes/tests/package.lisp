;;;; package.lisp --- test package definition

(defpackage #:dsh.deliverables.workspace-changes/tests
  (:use #:cl #:fiveam #:dsh.deliverables.workspace-changes)
  (:export #:run-tests #:workspace-changes-suite))
