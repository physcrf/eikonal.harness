;;;; suite.lisp --- the test suite and its entry point

(in-package #:cordis-timer/tests)

(def-suite timer-suite
  :description "Common Lisp port of the Cordis disposable timer helpers.")

(in-suite timer-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'timer-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Cordis timer Common Lisp port~%" passed)
    (unless passed
      (error "cordis-timer test suite failed"))
    t))
