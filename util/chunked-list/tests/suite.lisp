;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.chunked-list/tests)

(def-suite chunked-list-suite
  :description "Persistent chunk chains: sharing, traversal, and checkpoint validation.")

(in-suite chunked-list-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'chunked-list-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness chunked list Common Lisp port~%" passed)
    (unless passed
      (error "The harness chunked list test suite failed."))
    passed))
