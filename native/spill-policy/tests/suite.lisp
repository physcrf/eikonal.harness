;;;; suite.lisp --- the suite and its entry point
;;;;
;;;; The fixtures are the source suite's: the historical notice, the artifact it
;;;; formats against, and the first-replacement helper its malformed-notice cases
;;;; build with.  Only the mount moved — the plugin cases in INDEX.LISP construct
;;;; the native service through the compat bridge instead of loading a Cordis
;;;; plugin.

(in-package #:eikonal.harness.native.spill-policy/tests)

(def-suite spill-policy-suite
  :description "Persisted spill notice: spelling, omission forms, recognition, and the native retention service.")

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

(eikonal.harness.util.test-support:define-test-runner
    run-tests spill-policy-suite "Harness spill policy Common Lisp port")
