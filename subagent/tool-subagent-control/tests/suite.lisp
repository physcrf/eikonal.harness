;;;; suite.lisp --- the system's entry point
;;;;
;;;; The package carries two independently loadable plugins, so its cases live in
;;;; one suite per plugin and this is the one place that runs both.  A `test-op'
;;;; enters here, which is why the entry point is not inside either case file.

(in-package #:eikonal.harness.subagent.tool-subagent-control/tests)

(defun run-tests ()
  "Run both suites and report; signals when anything failed."
  (let* ((results (run '(control-suite list-agents-suite)))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness subagent control tools Common Lisp port~%" passed)
    (unless passed
      (error "The harness subagent control tools test suite failed."))
    passed))
