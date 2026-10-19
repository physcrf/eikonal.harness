;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.extensions.tool-cordis/tests
  (:use #:cl #:fiveam #:eikonal.harness.extensions.tool-cordis)
  (:export #:run-tests #:tool-cordis-suite))
