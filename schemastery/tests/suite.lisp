;;;; suite.lisp --- the test suite and its entry point

(in-package #:schemastery/tests)

(def-suite schemastery-suite
  :description "Common Lisp port of Schemastery.")

(in-suite schemastery-suite)

(defun catch-validation-error (thunk)
  "Call THUNK and return the VALIDATION-ERROR it signals, or NIL.

Lets a test read the condition's slots, which `signals` alone does not."
  (handler-case (progn (funcall thunk) nil)
    (validation-error (condition) condition)))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'schemastery-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Schemastery Common Lisp port~%" passed)
    (unless passed
      (error "schemastery test suite failed"))
    t))
