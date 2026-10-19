;;;; output-retention.lisp --- retention, omission metadata, and wording

(in-package #:eikonal.harness.util.output-retention/tests)

(in-suite output-retention-suite)

(defun decision (retainer value)
  "RETRAINER's push decision for VALUE, as a list of the two values."
  (multiple-value-list (if (typep retainer 'item-retainer)
                           (item-retainer-push retainer value)
                           (text-retainer-push retainer value))))

(defun omitted (kind &optional count)
  "The omission metadata of KIND, with COUNT when KIND is :EXACT."
  (if count (list :kind kind :count count) (list :kind kind)))

;;; ---------------------------------------------------------------------------
;;; ItemRetainer — head retention
;;; ---------------------------------------------------------------------------

(test keeps-the-first-max-items-while-draining-for-an-exact-count
  (let ((retainer (make-item-retainer '(:kind :head :max-items 2))))
    (is (equal '(t nil) (decision retainer "a")))
    (is (equal '(t nil) (decision retainer "b")))
    (is (equal '(nil t) (decision retainer "c")))
    (let ((result (item-retainer-finish retainer)))
      (is (equalp #("a" "b") (retained-items-items result)))
      (is (= 2 (retained-items-kept result)))
      (is (= 3 (retained-items-seen result)))
      (is (retained-items-truncated result))
      (is (equal (omitted :exact 1) (retained-items-omitted result))))))

(test reports-none-when-everything-fits
  (let ((retainer (make-item-retainer '(:kind :head :max-items 3))))
    (item-retainer-push retainer 1)
    (item-retainer-push retainer 2)
    (let ((result (item-retainer-finish retainer)))
      (is (equalp #(1 2) (retained-items-items result)))
      (is (not (retained-items-truncated result)))
      (is (equal (omitted :none) (retained-items-omitted result))))))

(test keeps-draining-past-the-cap-for-an-exact-omitted-count
  (let ((retainer (make-item-retainer '(:kind :head :max-items 1))))
    (is (equal '(t nil) (decision retainer "a")))
    (is (equal '(nil t) (decision retainer "b")))
    (is (equal '(nil t) (decision retainer "c")))
    (let ((result (item-retainer-finish retainer)))
      (is (equalp #("a") (retained-items-items result)))
      (is (= 3 (retained-items-seen result)))
      (is (equal (omitted :exact 2) (retained-items-omitted result))))))

;;; ---------------------------------------------------------------------------
;;; ItemRetainer — zero budget
;;; ---------------------------------------------------------------------------

(test a-zero-budget-keeps-nothing-and-counts-every-item
  (let ((retainer (make-item-retainer '(:kind :head :max-items 0))))
    (is (equal '(nil t) (decision retainer "a")))
    (let ((result (item-retainer-finish retainer)))
      (is (equalp #() (retained-items-items result)))
      (is (= 0 (retained-items-kept result)))
      (is (equal (omitted :exact 1) (retained-items-omitted result))))))

(test rejects-a-non-integer-or-negative-max-items
  (signals retention-error (make-item-retainer '(:kind :head :max-items -1)))
  (signals retention-error (make-item-retainer '(:kind :head :max-items 1.5))))

;;; ---------------------------------------------------------------------------
;;; TextRetainer — head
;;; ---------------------------------------------------------------------------

(test head-keeps-the-prefix-and-counts-omitted-bytes-exactly
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 5))))
    (is (equal '(t nil) (decision retainer "abc")))
    ;; "de" fills the cap exactly (5 bytes) and is still fully kept.
    (is (equal '(t nil) (decision retainer "de")))
    (is (equal '(nil t) (decision retainer "fgh")))
    (let ((result (text-retainer-finish retainer)))
      (is (string= "abcde" (retained-text-text result)))
      (is (retained-text-truncated result))
      (is (equal (omitted :exact 3) (retained-text-omitted-bytes result))))))

(test a-partially-dropped-chunk-is-not-fully-kept
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 4))))
    (text-retainer-push retainer "ab")
    ;; "cde" straddles the cap: c and d fit, e drops.
    (is (equal '(nil t) (decision retainer "cde")))
    (is (string= "abcd" (retained-text-text (text-retainer-finish retainer))))))

(test head-keeps-draining-past-the-cap
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 3))))
    (text-retainer-push retainer "abc")
    (is (equal '(nil t) (decision retainer "defg")))
    (let ((result (text-retainer-finish retainer)))
      (is (string= "abc" (retained-text-text result)))
      (is (equal (omitted :exact 4) (retained-text-omitted-bytes result))))))

;;; ---------------------------------------------------------------------------
;;; TextRetainer — tail
;;; ---------------------------------------------------------------------------

(test tail-keeps-the-final-max-bytes-and-reports-exact-omission
  (let ((retainer (make-text-retainer '(:kind :tail :max-bytes 4))))
    (is (equal '(nil t) (decision retainer "hello")))
    (text-retainer-push retainer "world")
    (let ((result (text-retainer-finish retainer)))
      (is (string= "orld" (retained-text-text result))) ; last 4 bytes of helloworld
      (is (retained-text-truncated result))
      (is (equal (omitted :exact 6) (retained-text-omitted-bytes result))))))

(test tail-keeps-everything-under-the-cap
  (let ((retainer (make-text-retainer '(:kind :tail :max-bytes 100))))
    (text-retainer-push retainer "short")
    (let ((result (text-retainer-finish retainer)))
      (is (string= "short" (retained-text-text result)))
      (is (not (retained-text-truncated result)))
      (is (equal (omitted :none) (retained-text-omitted-bytes result))))))

(test tail-drops-old-chunks-as-they-slide-out
  (let ((retainer (make-text-retainer '(:kind :tail :max-bytes 3))))
    (dolist (chunk '("11" "22" "33" "44"))
      (text-retainer-push retainer chunk))
    ;; only the final 3 bytes survive; earlier whole chunks are dropped
    (is (string= "344" (retained-text-text (text-retainer-finish retainer))))))

;;; ---------------------------------------------------------------------------
;;; TextRetainer — headTail
;;; ---------------------------------------------------------------------------

(test head-tail-keeps-a-stable-head-and-tail-omitting-the-middle
  (let ((retainer (make-text-retainer '(:kind :head-tail :head-bytes 3 :tail-bytes 3))))
    (text-retainer-push retainer "abcdefghij") ; head abc, tail hij, middle defg omitted
    (let ((result (text-retainer-finish retainer)))
      (is (string= "abchij" (retained-text-text result)))
      (is (retained-text-truncated result))
      (is (equal (omitted :exact 4) (retained-text-omitted-bytes result))))))

(test head-tail-does-not-double-count-when-it-covers-the-stream
  (let ((retainer (make-text-retainer '(:kind :head-tail :head-bytes 3 :tail-bytes 3))))
    (text-retainer-push retainer "abcdef") ; exactly head(3) + tail(3)
    (let ((result (text-retainer-finish retainer)))
      (is (string= "abcdef" (retained-text-text result)))
      (is (not (retained-text-truncated result)))
      (is (equal (omitted :none) (retained-text-omitted-bytes result))))))

(test head-tail-does-not-drop-a-codepoint-spanning-the-split
  ;; With head+tail covering the whole stream the split is artificial, so a
  ;; multibyte codepoint may straddle it.  "éab" is C3 A9 61 62; head 1 + tail 3
  ;; covers all four with nothing omitted, but the split falls inside "é".  The
  ;; bytes are contiguous, so the whole "éab" must survive.
  (let ((retainer (make-text-retainer '(:kind :head-tail :head-bytes 1 :tail-bytes 3))))
    (text-retainer-push retainer "éab")
    (let ((result (text-retainer-finish retainer)))
      (is (string= "éab" (retained-text-text result)))
      (is (not (retained-text-truncated result)))
      (is (equal (omitted :none) (retained-text-omitted-bytes result))))))

(test head-tail-trims-boundary-partials-once-a-real-middle-is-omitted
  ;; With a genuine gap the two sides are true cuts: "€" (3 bytes) split across
  ;; the omitted middle must not resurface as a replacement char on either side.
  (let ((retainer (make-text-retainer '(:kind :head-tail :head-bytes 2 :tail-bytes 2))))
    (text-retainer-push retainer "a€€b")
    (let* ((result (text-retainer-finish retainer))
           (text (retained-text-text result)))
      (is (retained-text-truncated result))
      (is (not (find (code-char #xfffd) text)))
      (is (char= #\a (char text 0)))
      (is (char= #\b (char text (1- (length text))))))))

;;; ---------------------------------------------------------------------------
;;; TextRetainer — zero budgets
;;; ---------------------------------------------------------------------------

(test head-with-a-zero-budget-keeps-nothing-and-counts-every-byte
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 0))))
    (is (equal '(nil t) (decision retainer "x")))
    (let ((result (text-retainer-finish retainer)))
      (is (string= "" (retained-text-text result)))
      (is (equal (omitted :exact 1) (retained-text-omitted-bytes result))))))

(test an-empty-stream-omits-nothing
  (let* ((retainer (make-text-retainer '(:kind :head-tail :head-bytes 2 :tail-bytes 2)))
         (result (text-retainer-finish retainer)))
    (is (string= "" (retained-text-text result)))
    (is (not (retained-text-truncated result)))
    (is (equal (omitted :none) (retained-text-omitted-bytes result)))))

(test rejects-non-integer-or-negative-byte-budgets
  (signals retention-error (make-text-retainer '(:kind :head :max-bytes -1)))
  (signals retention-error (make-text-retainer '(:kind :tail :max-bytes 2.5)))
  (signals retention-error
    (make-text-retainer '(:kind :head-tail :head-bytes -1 :tail-bytes 2)))
  (signals retention-error
    (make-text-retainer '(:kind :head-tail :head-bytes 2 :tail-bytes 1.1))))

;;; ---------------------------------------------------------------------------
;;; TextRetainer — UTF-8 boundary handling
;;; ---------------------------------------------------------------------------

(test trims-a-partial-codepoint-at-the-head-cut
  ;; "€" is 3 bytes (E2 82 AC).  A 2-byte head cap keeps "a" (61) and the first
  ;; byte of "€" (E2); that partial lead byte is trimmed rather than decoded to
  ;; a replacement char.  The count is against the bytes actually returned: 5
  ;; total - 1 kept = 4, not the pre-trim budget of 3.
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 2))))
    (text-retainer-push retainer "a€b")
    (let ((result (text-retainer-finish retainer)))
      (is (string= "a" (retained-text-text result)))
      (is (not (find (code-char #xfffd) (retained-text-text result))))
      (is (equal (omitted :exact 4) (retained-text-omitted-bytes result))))))

(test trims-a-leading-partial-codepoint-at-the-tail-cut
  ;; A tail cap of 2 over "a€b" (5 bytes) keeps AC 62; AC is a continuation byte,
  ;; the middle of "€", so it is dropped and the tail begins on a boundary.
  (let ((retainer (make-text-retainer '(:kind :tail :max-bytes 2))))
    (text-retainer-push retainer "a€b")
    (let ((result (text-retainer-finish retainer)))
      (is (string= "b" (retained-text-text result)))
      (is (not (find (code-char #xfffd) (retained-text-text result))))
      (is (equal (omitted :exact 4) (retained-text-omitted-bytes result))))))

(test the-omitted-count-matches-the-bytes-actually-absent
  ;; "a€€b" is 8 bytes.  head 2 keeps "a" plus a partial E2, trimmed to "a";
  ;; tail 2 keeps a partial AC plus "b", trimmed to "b".  The retained text is 2
  ;; bytes, so the count must be 8 - 2 = 6, not the budget's 8 - 2 - 2 = 4.
  (let ((retainer (make-text-retainer '(:kind :head-tail :head-bytes 2 :tail-bytes 2))))
    (text-retainer-push retainer "a€€b")
    (let* ((result (text-retainer-finish retainer))
           (retained-bytes (length (utf8 (retained-text-text result)))))
      (is (equal (omitted :exact (- 8 retained-bytes))
                 (retained-text-omitted-bytes result))))))

(test preserves-a-whole-multibyte-codepoint-that-fits-exactly
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 3))))
    (text-retainer-push retainer "€x") ; "€" is exactly 3 bytes
    (is (string= "€" (retained-text-text (text-retainer-finish retainer))))))

(test does-not-reconstruct-a-codepoint-across-the-omitted-middle
  ;; head ends mid-"€" and tail starts mid-another "€"; neither cut may glue a
  ;; valid codepoint across the gap.
  (let ((retainer (make-text-retainer '(:kind :head-tail :head-bytes 2 :tail-bytes 2))))
    (text-retainer-push retainer "€€€") ; 9 bytes
    (let ((result (text-retainer-finish retainer)))
      (is (not (find (code-char #xfffd) (retained-text-text result))))
      (is (retained-text-truncated result)))))

(test accepts-a-raw-octet-vector-chunk
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 2))))
    (text-retainer-push retainer (utf8 "xy"))
    (text-retainer-push retainer (utf8 "z"))
    (is (string= "xy" (retained-text-text (text-retainer-finish retainer))))))

(test trims-a-partial-two-byte-codepoint-at-the-head-cut
  ;; "é" is 2 bytes (C3 A9).  A 2-byte head cap over "aé" keeps "a" (61) and the
  ;; lead byte of "é" (C3), an incomplete 2-byte sequence to trim.
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 2))))
    (text-retainer-push retainer "aé")
    (let ((result (text-retainer-finish retainer)))
      (is (string= "a" (retained-text-text result)))
      (is (not (find (code-char #xfffd) (retained-text-text result)))))))

(test trims-a-partial-four-byte-codepoint-at-the-head-cut
  ;; "😀" is 4 bytes (F0 9F 98 80).  A 3-byte head cap keeps "a" and the first
  ;; two bytes of the emoji, an incomplete 4-byte sequence that must be trimmed.
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 3))))
    (text-retainer-push retainer "a😀")
    (let ((result (text-retainer-finish retainer)))
      (is (string= "a" (retained-text-text result)))
      (is (not (find (code-char #xfffd) (retained-text-text result)))))))

(test keeps-a-whole-four-byte-codepoint-that-fits-exactly
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 4))))
    (text-retainer-push retainer "😀x")
    (is (string= "😀" (retained-text-text (text-retainer-finish retainer))))))

(test leaves-a-head-cut-ending-on-a-stray-continuation-run-untouched
  ;; A cut whose trailing bytes are all continuation bytes with no lead in reach
  ;; is not a trimmable incomplete sequence: the trimmer bails and leaves them
  ;; for the non-fatal decoder.  0x80 0x80 are bare continuation bytes, and the
  ;; head keeps just those two; only the trailing "z" is omitted by the cap.
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 2))))
    (text-retainer-push retainer (octets #x80 #x80 #x7a))
    (is (equal (omitted :exact 1)
               (retained-text-omitted-bytes (text-retainer-finish retainer))))))

(test leaves-a-head-cut-ending-on-an-invalid-lead-byte-untouched
  ;; 0xF8 is not a valid UTF-8 lead byte.  The trimmer recognizes it as "not a
  ;; lead" and leaves it rather than trimming a phantom partial sequence.
  (let ((retainer (make-text-retainer '(:kind :head :max-bytes 1))))
    (text-retainer-push retainer (octets #xf8 #x61)) ; 0xF8 kept, "a" dropped
    (is (equal (omitted :exact 1)
               (retained-text-omitted-bytes (text-retainer-finish retainer))))))

;;; ---------------------------------------------------------------------------
;;; describeOmitted — false precision safety
;;; ---------------------------------------------------------------------------

(test describe-omitted-prints-an-exact-count
  (is (string= "Omitted 3 items." (describe-omitted (omitted :exact 3) 'items)))
  (is (string= "Omitted 12 bytes." (describe-omitted (omitted :exact 12) 'bytes))))

(test describe-omitted-prints-no-count-for-unknown-omission
  (is (string= "More lines were omitted." (describe-omitted (omitted :unknown) 'lines))))

(test describe-omitted-returns-empty-when-nothing-was-omitted
  (is (string= "" (describe-omitted (omitted :none) 'chars))))

;;; ---------------------------------------------------------------------------
;;; formatRetentionNotice
;;; ---------------------------------------------------------------------------

(defun notice (omitted)
  "A grep notice that omitted OMITTED."
  (list :scope "grep" :strategy :head :unit 'items :limit 100 :kept 100 :omitted omitted))

(test format-notice-joins-the-clause-with-the-recovery-guidance
  (is (string=
       "Omitted 25 items. Results capped at 100. Narrow the pattern, path, or include to see more."
       (format-retention-notice
        (notice (omitted :exact 25))
        (lambda (notice)
          (format nil "Results capped at ~d. Narrow the pattern, path, or include to see more."
                  (getf notice :kept)))))))

(test format-notice-omits-the-empty-half-when-nothing-was-omitted
  (is (string= "Recovery text."
               (format-retention-notice (notice (omitted :none))
                                        (lambda (notice) (declare (ignore notice)) "Recovery text.")))))

(test format-notice-omits-the-empty-half-when-the-tool-supplies-none
  (is (string= "Omitted 2 items."
               (format-retention-notice (notice (omitted :exact 2))
                                        (lambda (notice) (declare (ignore notice)) "")))))

(test format-notice-passes-the-whole-notice-to-the-recovery-builder
  (let ((head-tail (list :scope "bash stdout" :strategy :head-tail :unit 'bytes
                         :limit (list :head 2000 :tail 2000) :kept 4000
                         :omitted (omitted :exact 500))))
    (is (string= "Omitted 500 bytes. Kept 2000B head + 2000B tail."
                 (format-retention-notice
                  head-tail
                  (lambda (notice)
                    (let ((limit (getf notice :limit)))
                      (if (listp limit)
                          (format nil "Kept ~dB head + ~dB tail."
                                  (getf limit :head) (getf limit :tail))
                          ""))))))))
