;;;; package.lisp --- test package definition

(defpackage #:dsh.workspace.workspace/tests
  (:use #:cl #:fiveam #:dsh.workspace.workspace)
  (:export #:run-tests #:workspace-suite))
