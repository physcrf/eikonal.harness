;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.spill.spill/tests)

(def-suite spill-suite
  :description "The spill seam: registration, duplicate rejection, disposal.")

(in-suite spill-suite)

(eikonal.harness.util.test-support:define-test-runner
    run-tests spill-suite "Harness spill Common Lisp port")
