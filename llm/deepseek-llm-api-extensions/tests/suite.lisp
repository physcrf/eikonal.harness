;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.llm.deepseek-llm-api-extensions/tests)

(def-suite api-extensions-suite
  :description "The DeepSeek top-level request-field registry.")

(in-suite api-extensions-suite)

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests api-extensions-suite "DeepSeek LLM API extension registry Common Lisp port")
