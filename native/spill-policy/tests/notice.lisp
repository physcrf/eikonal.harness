;;;; notice.lisp --- the persisted notice convention

(in-package #:eikonal.harness.native.spill-policy/tests)

(in-suite spill-policy-suite)

(test preserves-the-historical-spelling-independently-of-the-formatter
  ;; The literal is what older output carries.  It is written out here rather than
  ;; taken from the formatter, so the two directions of this file are checked
  ;; against something neither of them produced.
  (let ((historical "(Omitted 50000 bytes. Full formatted result stored at: /spill/output.txt. Read the file.)"))
    (is (string= historical
                 (format-spill-notice (list :kind :exact :count 50000) +ref+)))
    (is (has-spill-notice historical))
    (is (has-spill-notice (format nil "failed~%[exit code: 7]~2%~a" historical)))))

(test recognizes-every-omission-form-the-producer-can-format
  (dolist (omitted (list (list :kind :none)
                         (list :kind :unknown)
                         (list :kind :exact :count 0)))
    (let ((notice (format-spill-notice omitted +ref+)))
      (is (has-spill-notice notice))
      (is (has-spill-notice (format nil "preview~2%~a" notice))))))

(test keeps-locator-and-retrieval-text-opaque
  ;; A locator may hold parentheses, a hint may hold parentheses and blank lines.
  ;; Neither may be mistaken for the notice's own punctuation.
  (let ((notice (format-spill-notice
                 (list :kind :exact :count 42)
                 (list :locator "/spill/报告 (1).txt"
                       :retrieval-hint (format nil "Read it.~2%(additional guidance)")))))
    (is (has-spill-notice notice))
    (is (has-spill-notice (format nil "preview~2%~a" notice)))))

(test scans-repeated-non-notice-prefixes-without-losing-the-final-notice
  ;; Every two characters of the prefix look like the start of a notice, so the
  ;; scan walks all of them before reaching the real one at the end.
  (let ((prefix (with-output-to-string (stream)
                  (dotimes (index 20000)
                    (declare (ignore index))
                    (write-string (format nil "~2%(ordinary output") stream)))))
    (is (not (has-spill-notice (concatenate 'string prefix ")"))))
    (let ((notice (format-spill-notice (list :kind :exact :count 42) +ref+)))
      (is (has-spill-notice (format nil "~a~2%~a" prefix notice))))))

(test rejects-ordinary-partial-non-final-and-malformed-notice-text
  (let ((notice (format-spill-notice (list :kind :exact :count 42) +ref+)))
    (dolist (text (list ""
                        "ordinary output)"
                        "(ordinary output)"
                        (format nil "~2%(ordinary output)")
                        (concatenate 'string "prefix" notice)
                        (subseq notice 0 (1- (length notice)))
                        (format nil "~a~%other output" notice)
                        (replace-first notice "42" "-1")
                        (replace-first notice "42" "1.5")
                        (replace-first notice "42" "0042")
                        (replace-first notice "Omitted" "Ignored")
                        (replace-first notice ". Read the file." "")))
      (is (not (has-spill-notice text))))))
