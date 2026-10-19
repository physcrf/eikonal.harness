;;;; package.lisp --- test package definition

(defpackage #:dsh.workflow.tool-workflow/tests
  (:use #:cl #:fiveam #:dsh.workflow.tool-workflow)
  (:export #:run-tests #:tool-workflow-suite))
