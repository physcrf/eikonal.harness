;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.native.llm-retry/tests)

(def-suite retry-suite
  :description "Provider-routed request retry decisions.")

(in-suite retry-suite)

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests retry-suite "Provider-routed retry policy Common Lisp port")
