;;;; package.lisp --- test package

(defpackage #:eikonal.harness.fs.fs-observation-policy/tests
  (:use #:cl #:fiveam #:eikonal.harness.fs.fs #:eikonal.harness.fs.fs-observation-policy)
  (:export #:run-tests))
