;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.boot.hmr/tests
  (:use #:cl #:fiveam #:eikonal.harness.boot.hmr)
  (:export #:run-tests #:hmr-suite))
