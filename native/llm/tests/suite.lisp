;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.native.llm/tests)

(def-suite llm-suite
  :description "The provider-neutral LLM vocabulary and the algorithms over it.")

(in-suite llm-suite)

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a block vector would
never match what the code produced; EQUALP would, but it is case-insensitive on
strings, which would let a tag of the wrong case pass.  This compares vectors
element-wise and conses pairwise, in order, and falls back to EQUAL for atoms,
which keeps strings case-sensitive and keywords comparable."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests llm-suite "Harness LLM vocabulary Common Lisp port")
