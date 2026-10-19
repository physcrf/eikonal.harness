;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.spill.spill/tests)

(def-suite spill-suite
  :description "The spill seam: registration, duplicate rejection, disposal.")

(in-suite spill-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'spill-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness spill Common Lisp port~%" passed)
    (unless passed
      (error "The harness spill test suite failed."))
    passed))
