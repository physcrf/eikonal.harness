;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.llm.deepseek-llm-api-extensions/tests)

(def-suite api-extensions-suite
  :description "The DeepSeek top-level request-field registry.")

(in-suite api-extensions-suite)

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'api-extensions-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: DeepSeek LLM API extension registry Common Lisp port~%"
            passed)
    (unless passed
      (error "The DeepSeek LLM API extension registry test suite failed."))
    passed))
