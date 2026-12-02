;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.tool-cordis/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.tool-cordis)
  (:export #:run-tests #:tool-cordis-suite))
