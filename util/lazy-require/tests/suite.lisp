;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.lazy-require/tests)

(def-suite lazy-require-suite
  :description "The caller-relative lazy loader: a loaded value answered through a zero-argument closure.")

(in-suite lazy-require-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'lazy-require-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness lazy-require Common Lisp port~%" passed)
    (unless passed
      (error "The harness lazy-require test suite failed."))
    passed))
