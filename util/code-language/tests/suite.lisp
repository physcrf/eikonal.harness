;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.code-language/tests)

(def-suite code-language-suite
  :description "The shared file-extension table and the read card's persisted hint.")

(in-suite code-language-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'code-language-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness code-language Common Lisp port~%" passed)
    (unless passed
      (error "The harness code-language test suite failed."))
    passed))
