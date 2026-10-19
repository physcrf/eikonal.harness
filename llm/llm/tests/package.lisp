;;;; package.lisp --- test package

(defpackage #:eikonal.harness.llm.llm/tests
  (:use #:cl #:fiveam #:eikonal.harness.llm.llm)
  (:export #:run-tests))
