;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.chunked-list/tests)

(def-suite chunked-list-suite
  :description "Persistent chunk chains: sharing, traversal, and checkpoint validation.")

(in-suite chunked-list-suite)

(eikonal.harness.util.test-support:define-test-runner
    run-tests chunked-list-suite "Harness chunked list Common Lisp port")
