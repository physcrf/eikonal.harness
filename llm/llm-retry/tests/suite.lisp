;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.llm.llm-retry/tests)

(def-suite retry-suite
  :description "Provider-routed request retry decisions.")

(in-suite retry-suite)

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'retry-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Provider-routed retry policy Common Lisp port~%" passed)
    (unless passed
      (error "The provider-routed retry policy test suite failed."))
    passed))
