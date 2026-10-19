;;;; suite.lisp --- the suite and the entry point

(in-package #:eikonal.harness.util.http/tests)

(def-suite http-suite
  :description "The host HTTP transport over a real socket.")

(in-suite http-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'http-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness HTTP transport Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness HTTP transport test suite failed."))
    passed))
