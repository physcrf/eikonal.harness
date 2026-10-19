;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.deque/tests)

(def-suite deque-suite
  :description "Circular storage: order, growth, compaction, and release.")

(in-suite deque-suite)

(defun storage (deque)
  "DEQUE's backing storage.

Retention is the behaviour under test and the storage has no public query, so
the tests read it the way the original's do, through the object itself."
  (eikonal.harness.util.deque::deque-buffer deque))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'deque-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness deque Common Lisp port~%" passed)
    (unless passed
      (error "The harness deque test suite failed."))
    passed))
