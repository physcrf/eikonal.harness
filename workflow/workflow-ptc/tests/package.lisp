;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.workflow.workflow-ptc/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.workflow.workflow-ptc)
  (:export #:run-tests #:workflow-ptc-suite))
