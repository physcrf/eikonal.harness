;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.lazy-require/tests)

(def-suite lazy-require-suite
  :description "The caller-relative lazy loader: a loaded value answered through a zero-argument closure.")

(in-suite lazy-require-suite)

(eikonal.harness.util.test-support:define-test-runner
    run-tests lazy-require-suite "Harness lazy-require Common Lisp port")
