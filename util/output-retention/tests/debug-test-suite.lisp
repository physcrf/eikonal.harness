;;;; suite.lisp --- the debug-policy suite

(in-package #:eikonal.harness.util.debug-policy/tests)

(def-suite debug-policy-suite
  :description "The dev image's :debug policy decides between the debugger and the previous hook.")

(in-suite debug-policy-suite)
