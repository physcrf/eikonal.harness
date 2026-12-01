;;;; package.lisp --- test package

(defpackage #:eikonal.harness.native.llm/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.llm)
  (:export #:run-tests))
