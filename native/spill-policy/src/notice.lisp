;;;; notice.lisp --- the persisted spill notice
;;;;
;;;; Port of @deepseek-ai/dsh-spill-policy (src/notice.ts).
;;;;
;;;; When a retained preview overflows, the text that was dropped is written to a
;;;; spill artifact and a notice recording where it went is appended to what the
;;;; model sees.  This file owns the spelling of that notice and the scan that
;;;; recognizes it again after the text has been persisted and read back.  The
;;;; spelling is a stored convention, so the two directions are written from the
;;;; same constants and neither may drift.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The omission clause is computed, not hardcoded
;;;;     `EXACT_OMISSION` is `describeOmitted({kind: 'exact', count: 0}, 'bytes')`
;;;;     and `COUNT_OFFSET` and `COUNT_SUFFIX` are found inside it, so the count
;;;;     the reader parses back is the count the formatter writes.  The same is
;;;;     done here: the constants are derived from DESCRIBE-OMITTED at load time
;;;;     rather than spelled out.
;;;;
;;;;   Numbers are read strictly
;;;;     The original reads the count with `Number(...)` and then requires
;;;;     `Number.isSafeInteger`, which accepts spellings this port refuses: "0x1A",
;;;;     "1e3", " 42 ", "+42", and the empty string all have a numeric value.
;;;;     The parser here takes an optional sign and decimal digits and nothing
;;;;     else, and refuses anything above 2^53-1.  The difference is unobservable,
;;;;     because the parsed count is only ever used to format a clause that must
;;;;     then be character-equal to the text it came from, and none of those
;;;;     spellings is the canonical spelling of the value it denotes.  The empty
;;;;     slice is refused up front for the same reason, since it would denote zero
;;;;     and "Omitted 0 bytes." is longer than any text that could produce it.
;;;;
;;;;   The locator and the hint are read through accessors
;;;;     The original imports both types and reads `ref.locator` and
;;;;     `ref.retrievalHint` off the object; here they are plist keys read through
;;;;     EIKONAL.HARNESS.SPILL.SPILL's accessors, which is why the import is a real dependency
;;;;     rather than a type-only one.
;;;;
;;;;   The scan is spelled with SEARCH
;;;;     `text.indexOf(needle, start)` and `(search needle text :start2 start)` are
;;;;     the same walk, and the original's `slice(start, -1)` — the candidate is
;;;;     the text up to the final close paren — is the SUBSEQ that stops one
;;;;     character short of the end.

(in-package #:eikonal.harness.native.spill-policy)

;;; ---------------------------------------------------------------------------
;;; The spelling
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +open+ "("
  :test #'equalp
  :documentation "The notice opens with this character.")

(alexandria:define-constant +close+ ")"
  :test #'equalp
  :documentation "The notice closes with this character.")

(alexandria:define-constant +location+ " Full formatted result stored at: "
  :test #'equalp
  :documentation "What stands between the omission clause and the locator.

The leading space is part of it, which is why the scan looks for it from the
second character of a candidate rather than from the first.")

(alexandria:define-constant +guidance-separator+ ". "
  :test #'equalp
  :documentation "What stands between the locator and the retrieval hint.")

(defparameter +separator+ (make-string 2 :initial-element #\Newline)
  "What stands between a preview and the notice appended to it.")

(defparameter +exact-omission+
  (describe-omitted (list :kind :exact :count 0) "bytes")
  "The clause for an exactly known count of zero, the shape the reader parses.

The count in it is the one place a formatted clause varies, so it is located once
here and the reader reads the number back out of this same string.")

(defparameter +count-offset+ (position #\0 +exact-omission+)
  "Where the count starts in +EXACT-OMISSION+.")

(defparameter +count-suffix+
  (subseq +exact-omission+ (1+ +count-offset+))
  "What follows the count in +EXACT-OMISSION+.")

;;; ---------------------------------------------------------------------------
;;; Formatting
;;; ---------------------------------------------------------------------------

(defun format-spill-notice (omitted ref)
  "Render the notice appended to a retained preview.

OMITTED is the retention metadata and REF an artifact plist carrying :LOCATOR and
:RETRIEVAL-HINT.  The result has no leading preview separator; the caller adds
one, and HAS-SPILL-NOTICE reads it back from there."
  (concatenate 'string
               +open+
               (describe-omitted omitted "bytes")
               +location+
               (spill-ref-locator ref)
               +guidance-separator+
               (spill-ref-retrieval-hint ref)
               +close+))

;;; ---------------------------------------------------------------------------
;;; Recognition
;;; ---------------------------------------------------------------------------

(defun %starts-with (prefix text)
  "Whether TEXT begins with PREFIX, the original's `String.startsWith`."
  (let ((length (length prefix)))
    (and (<= length (length text))
         (string= prefix text :end2 length))))

(defun %ends-with (suffix text)
  "Whether TEXT ends with SUFFIX, the original's `String.endsWith`."
  (let ((length (length suffix))
        (end (length text)))
    (and (<= length end)
         (string= suffix text :start2 (- end length)))))

(defun %decimal-integer (text)
  "TEXT as an integer, or NIL when it is not one.

Only an optional minus sign followed by decimal digits is accepted, and the value
must fit in 2^53-1.  See the file header for why a narrower reading than the
original's `Number(...)` is unobservable."
  (let* ((negative (and (plusp (length text)) (char= (char text 0) #\-)))
         (start (if negative 1 0)))
    (when (and (< start (length text))
               (loop for index from start below (length text)
                     always (digit-char-p (char text index) 10)))
      (let ((magnitude (parse-integer text :start start :radix 10)))
        (when (<= magnitude 9007199254740991)
          (if negative (- magnitude) magnitude))))))

(defun %is-omission (text)
  "Whether TEXT is a clause DESCRIBE-OMITTED could have produced.

The original accepts the two count-free clauses by name and then round-trips a
count out of the third: the text has to equal what formatting that count writes."
  (or (string= text (describe-omitted (list :kind :none) "bytes"))
      (string= text (describe-omitted (list :kind :unknown) "bytes"))
      (let ((end (- (length text) (length +count-suffix+))))
        (when (> end +count-offset+)
          (let ((count (%decimal-integer (subseq text +count-offset+ end))))
            (and count
                 (<= 0 count)
                 (string= text (describe-omitted (list :kind :exact :count count)
                                                 "bytes"))))))))

(defun has-spill-notice (text)
  "Whether a complete notice occupies the end of TEXT.

TEXT is a whole recorded result, which may be a notice on its own or a preview
followed by one.  The scan walks the separator-open-paren pairs from the front,
so a notice is found wherever it starts, and the last one is the only one whose
guidance separator can follow it.

This identifies the text convention, not where the text came from: nothing here
authenticates the producer."
  (when (%ends-with +close+ text)
    (loop with needle = (concatenate 'string +separator+ +open+)
          with length = (length text)
          with start = 0
          for next = (search needle text :start2 start)
          for candidate = (subseq text start (or next (1- length)))
          do (let ((location (and (>= (length candidate) (length +open+))
                                  (search +location+ candidate
                                          :start2 (length +open+)))))
               (when (and (%starts-with +open+ candidate)
                          location
                          (%is-omission
                           (subseq candidate (length +open+) location)))
                 (return-from has-spill-notice
                   (and (search +guidance-separator+ text
                                :start2 (+ start location (length +location+)))
                        t))))
             (if next
                 (setf start (+ next (length +separator+)))
                 (return nil)))))
