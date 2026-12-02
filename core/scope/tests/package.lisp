;;;; package.lisp --- test package

(defpackage #:eikonal.harness.core.scope/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.host #:eikonal.harness.core.scope)
  (:export #:run-tests))
