;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.workflow.workflow/tests
  (:use #:cl #:fiveam #:eikonal.harness.workflow.workflow)
  (:export #:run-tests #:workflow-engine-suite))
