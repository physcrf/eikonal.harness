;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.workflow/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.workflow)
  (:export #:run-tests #:workflow-engine-suite))
