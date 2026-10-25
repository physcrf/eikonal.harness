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

(eikonal.harness.util.test-support:define-test-runner
    run-tests cmdline-suite "eikonal.harness.boot.cmdline Common Lisp port")
