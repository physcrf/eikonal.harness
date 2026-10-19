;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.workspace-path/tests)

(def-suite workspace-path-suite
  :description "Path classification, joining, display, and file addresses.")

(in-suite workspace-path-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'workspace-path-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness workspace path Common Lisp port~%" passed)
    (unless passed
      (error "The harness workspace path test suite failed."))
    passed))
