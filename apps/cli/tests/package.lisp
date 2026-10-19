;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.apps.cli/tests
  (:use #:cl #:fiveam #:eikonal.harness.apps.cli)
  (:export #:run-tests #:cli-suite))
