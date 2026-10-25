;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.workspace-path/tests)

(def-suite workspace-path-suite
  :description "Path classification, joining, display, and file addresses.")

(in-suite workspace-path-suite)

(eikonal.harness.util.test-support:define-test-runner
    run-tests workspace-path-suite "Harness workspace path Common Lisp port")
