;;;; package.lisp --- test package definition

(defpackage #:dsh.workflow.workflow-ptc/tests
  (:use #:cl #:fiveam #:dsh.workflow.workflow-ptc)
  (:export #:run-tests #:workflow-ptc-suite))
