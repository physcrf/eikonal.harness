;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:eikonal.harness.llm.llm-deepseek/tests)

(def-suite deepseek-suite
  :description "The DeepSeek LLM adapter: wire protocols, Files layer, and seams.")

(in-suite deepseek-suite)

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a wire message vector
would never match a literal one; EQUALP would, but it is case-insensitive on
strings, which would let a wire key of the wrong case pass.  This compares
vectors element-wise and conses pairwise, in order, and falls back to EQUAL."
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

(defun plist-replace (plist key value)
  "PLIST with KEY bound to VALUE, replacing an entry that is already there.

A plain APPEND would leave two entries and GETF would answer the first, which is
why a test that overrides one resolution hook needs this."
  (if (loop for (candidate) on plist by #'cddr thereis (eq candidate key))
      (loop for (candidate cell) on plist by #'cddr
            append (if (eq candidate key) (list key value) (list candidate cell)))
      (append plist (list key value))))

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(defun condition-code (thunk)
  "The stable code the condition THUNK signals carries, or NIL."
  (handler-case (progn (funcall thunk) nil)
    (eikonal.harness.llm.llm:harness-error (condition) (eikonal.harness.llm.llm:harness-error-code condition))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'deepseek-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: DeepSeek LLM adapter Common Lisp port~%" passed)
    (unless passed
      (error "The DeepSeek LLM adapter test suite failed."))
    passed))
