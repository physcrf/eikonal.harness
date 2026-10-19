;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.values/tests)

(def-suite values-suite
  :description "Lossless JSON validation, detached snapshots, and comparison.")

(in-suite values-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'values-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness values Common Lisp port~%" passed)
    (unless passed
      (error "The harness values test suite failed."))
    passed))
