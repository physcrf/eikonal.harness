;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.native.spill/tests)

(def-suite spill-suite
  :description "The spill seam: registration, duplicate rejection, disposal.")

(in-suite spill-suite)

(eikonal.harness.util.test-support:define-test-runner
    run-tests spill-suite "Native spill seam")
