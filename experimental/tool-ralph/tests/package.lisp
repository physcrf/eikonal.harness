;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.tool-ralph/tests
  (:use #:cl #:fiveam #:eikonal.harness.experimental.tool-ralph)
  (:export #:run-tests #:ralph-suite))
