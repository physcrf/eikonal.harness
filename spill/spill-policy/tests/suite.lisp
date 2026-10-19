;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.spill.spill-policy/tests)

(def-suite spill-policy-suite
  :description "Persisted spill notice: spelling, omission forms, recognition.")

(in-suite spill-policy-suite)

(defparameter +ref+
  (list :locator "/spill/output.txt" :retrieval-hint "Read the file.")
  "The artifact the original's specs format against.")

(defun replace-first (text target replacement)
  "TEXT with the first occurrence of TARGET replaced by REPLACEMENT.

The original's specs use `String.replace` with a string pattern, which replaces
one occurrence and leaves the rest alone; this is that, without a regex engine."
  (let ((position (search target text)))
    (if position
        (concatenate 'string
                     (subseq text 0 position)
                     replacement
                     (subseq text (+ position (length target))))
        text)))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'spill-policy-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness spill policy Common Lisp port~%" passed)
    (unless passed
      (error "The harness spill policy test suite failed."))
    passed))
