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

(eikonal.harness.util.test-support:define-test-runner
    run-tests deque-suite "Harness deque Common Lisp port")
