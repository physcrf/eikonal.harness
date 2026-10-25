;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.values/tests)

(def-suite values-suite
  :description "Lossless JSON validation, detached snapshots, and comparison.")

(in-suite values-suite)

(eikonal.harness.util.test-support:define-test-runner
    run-tests values-suite "Harness values Common Lisp port")
