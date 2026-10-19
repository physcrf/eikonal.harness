;;;; package.lisp --- test package definition

(defpackage #:dsh.workflow.workflow/tests
  (:use #:cl #:fiveam #:dsh.workflow.workflow)
  (:export #:run-tests #:workflow-engine-suite))
