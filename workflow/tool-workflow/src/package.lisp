;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.workflow.tool-workflow
  (:use #:cl)
  (:export
   #:render-workflow-result
   #:stop-reason-error
   #:job-outcome-of
   #:+workflow-stop-reasons+))
