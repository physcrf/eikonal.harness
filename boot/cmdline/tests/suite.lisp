;;;; suite.lisp --- the test suite and its entry point

(in-package #:eikonal.harness.boot.cmdline/tests)

(def-suite cmdline-suite
  :description "Common Lisp port of the harness command-line handoff.")

(in-suite cmdline-suite)

(defun a-launcher (&key (args '()) (exit #'identity) ready)
  "Publish a launcher's facts on a fresh context and return it.

EXIT defaults to a function that discards the code, because most tests are about
the arguments rather than about the exit request."
  (let ((ctx (make-context)))
    (provide-cmdline ctx :args args :exit exit :ready ready)
    ctx))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'cmdline-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: eikonal.harness.boot.cmdline Common Lisp port~%" passed)
    (unless passed
      (error "eikonal.harness.boot.cmdline test suite failed"))
    t))
