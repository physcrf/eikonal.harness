;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.workflow.tool-workflow/tests
  (:use #:cl #:fiveam #:eikonal.harness.workflow.tool-workflow)
  (:export #:run-tests #:tool-workflow-suite))
