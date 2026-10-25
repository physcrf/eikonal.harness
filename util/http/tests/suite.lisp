;;;; suite.lisp --- the suite and the entry point

(in-package #:eikonal.harness.util.http/tests)

(def-suite http-suite
  :description "The host HTTP transport over a real socket.")

(in-suite http-suite)

(eikonal.harness.util.test-support:define-test-runner
    run-tests http-suite "Harness HTTP transport Common Lisp port")
