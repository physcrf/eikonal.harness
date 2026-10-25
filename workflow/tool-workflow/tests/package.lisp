;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.workflow.tool-workflow/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.workflow.tool-workflow
        #:eikonal.harness.workflow.workflow)
  (:export #:run-tests #:tool-workflow-suite))
