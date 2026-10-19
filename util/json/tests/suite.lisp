;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.json/tests)

(def-suite json-suite
  :description "JSON reading and writing over the harness value model.")

(in-suite json-suite)

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a parsed array would
never match a literal one; EQUALP would, but it is case-insensitive on strings,
which would let a field name of the wrong case pass.  This compares vectors
element-wise and conses pairwise, in order, and falls back to EQUAL for atoms."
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

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'json-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness JSON Common Lisp port~%" passed)
    (unless passed
      (error "The harness JSON test suite failed."))
    passed))
