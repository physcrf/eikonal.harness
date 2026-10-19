;;;; package.lisp --- package definition

(defpackage #:dsh.workflow.tool-workflow
  (:use #:cl)
  (:export
   #:render-workflow-result
   #:stop-reason-error
   #:job-outcome-of
   #:+workflow-stop-reasons+))
