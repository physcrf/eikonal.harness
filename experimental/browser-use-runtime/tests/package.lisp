;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.browser-use-runtime/tests
  (:use #:cl #:fiveam #:eikonal.harness.experimental.browser-use-runtime)
  (:export #:run-tests #:browser-config-suite))
