;;;; output.lisp --- the combined byte ledger

(in-package #:eikonal.harness.ptc-runtime.ptc-runtime-node/tests)

(in-suite ptc-runtime-node-suite)

;;; ---------------------------------------------------------------------------
;;; Measuring a JSON string
;;;

(test a-serialized-string-counts-its-quotes-and-escapes
  ;; Plain text: quotes (2) plus the text's bytes.
  (is (= 7 (json-string-bytes-up-to "hello" 100)))
  ;; A quote and a backslash escape to two bytes each.
  (is (= 6 (json-string-bytes-up-to "a\"b" 100)))
  (is (= 6 (json-string-bytes-up-to "a\\b" 100)))
  ;; A short control escape is two bytes; other controls are six.
  (is (= 4 (json-string-bytes-up-to (string #\Newline) 100)))
  (is (= 8 (json-string-bytes-up-to (string (code-char 1)) 100)))
  ;; A non-ASCII character measures its UTF-8 width.
  (is (= 4 (json-string-bytes-up-to "é" 100)))
  ;; A character beyond the BMP measures four bytes (a surrogate pair on the wire).
  (is (= 6 (json-string-bytes-up-to (string (code-char #x1F600)) 100))))

(test a-string-over-its-budget-answers-nil
  (is (null (json-string-bytes-up-to "hello" 6)))
  (is (null (json-string-bytes-up-to "" 1)))
  (is (= 2 (json-string-bytes-up-to "" 2))))

(test truncation-keeps-whole-characters-within-the-budget
  (is (equal "ab" (truncate-json-string-bytes "abc" 4)))
  ;; A multibyte character is never split.
  (is (equal "a" (truncate-json-string-bytes (concatenate 'string "a" (string (code-char #x1F600)))
                                             4)))
  (is (equal "" (truncate-json-string-bytes "abc" 2))))

;;; ---------------------------------------------------------------------------
;;; Admitting logs
;;;

(test the-ledger-admits-logs-until-the-cap
  (let ((ledger (make-output-ledger :max-bytes 12)))
    ;; `[]' already costs 2 bytes; "abc" costs 5 with quotes, so 7 total.
    (is (output-ledger-admit ledger "abc"))
    (is (equal '("abc") (output-ledger-logs ledger)))
    ;; The second entry adds a separator comma and its quoted bytes.
    (is (output-ledger-admit ledger "de"))
    ;; A third would cross the 12-byte cap.
    (is (not (output-ledger-admit ledger "xyz")))
    (is (equal '("abc" "de") (output-ledger-logs ledger)))))

;;; ---------------------------------------------------------------------------
;;; Finalizing
;;;

(test a-successful-run-returns-its-logs-and-value
  (let ((ledger (make-output-ledger :max-bytes 100)))
    (output-ledger-admit ledger "one")
    (is (equal '(:logs ("one") :value 42)
               (output-ledger-success ledger 42 t)))
    ;; No value stated: only the logs.
    (is (equal '(:logs ("one"))
               (output-ledger-success ledger)))))

(test a-value-that-does-not-fit-becomes-the-limit-failure
  (let* ((ledger (make-output-ledger :max-bytes 20))
         (big (make-string 100 :initial-element #\a))
         (result (progn (output-ledger-admit ledger "log")
                        (output-ledger-success ledger big t))))
    ;; A half-written completion is worse than saying the output was too large, and the
    ;; diagnostic itself is truncated to whatever the cap still allows.
    (is (eq :output-limit (getf (getf result :error) :kind)))
    (let ((message (getf (getf result :error) :message)))
      (is (plusp (length message)))
      (is (eql 0 (search message "outer output exceeded 20 bytes"))))))

(test a-failure-message-that-does-not-fit-becomes-the-limit-failure
  (let* ((ledger (make-output-ledger :max-bytes 30))
         (message (make-string 60 :initial-element #\b)))
    (output-ledger-admit ledger "log")
    ;; The stated message itself is returned when it fits.
    (is (equal '(:logs ("log") :error (:kind :output-limit :message "boom"))
               (output-ledger-failure ledger "boom")))
    ;; An oversized diagnostic reports the output limit instead.
    (is (eq :output-limit (getf (getf (output-ledger-failure ledger message) :error)
                               :kind)))))

(test the-limit-keeps-a-fitting-prefix-of-the-final-log
  (let ((ledger (make-output-ledger :max-bytes 40 :overflow-message "too much")))
    (dolist (text (list "first" (make-string 200 :initial-element #\c) "third"))
      (output-ledger-admit ledger text))
    (let ((result (output-ledger-limit ledger)))
    ;; The first entry fits whole; the second is truncated; the third is dropped.
      (is (= 2 (length (getf result :logs))))
      (is (equal "first" (first (getf result :logs))))
      (is (< (length (second (getf result :logs))) 200))
      (is (equal "too much" (getf (getf result :error) :message))))))
