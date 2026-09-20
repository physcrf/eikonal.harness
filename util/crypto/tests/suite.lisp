;;;; suite.lisp --- the suite and its entry point

(in-package #:dsh.util.crypto/tests)

(def-suite crypto-suite
  :description "Canonical base64 and random version 4 identifiers.")

(in-suite crypto-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'crypto-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness crypto Common Lisp port~%" passed)
    (unless passed
      (error "The harness crypto test suite failed."))
    passed))
