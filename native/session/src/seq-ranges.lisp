;;;; seq-ranges.lisp --- lossless range encoding for stored source sequences
;;;;
;;;; Port of packages/core/session/src/seq-ranges.ts.
;;;;
;;;; A `tool/result' event that rewrites another cites every event it derives
;;;; from, and a compaction may cite thousands.  A stored form replaces each run
;;;; of three or more consecutive numbers with an inclusive pair, so the array a
;;;; durable log carries stays proportional to the number of runs rather than to
;;;; the number of cited events.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A range is a two-element vector
;;;;     `[start, end]' is `#(start end)'.  A vector is what this port spells a
;;;;     JSON array with, and a two-element list would be a plist whose keys are
;;;;     numbers — refused by `EIKONAL.HARNESS.UTIL.VALUES', which is the right refusal but
;;;;     the wrong error to reach a reader with.
;;;;
;;;;   A decoded entry is admitted one at a time
;;;;     The original's `assertSeq' is a TypeScript assertion function that
;;;;     narrows its argument's type in place; here each entry is checked where
;;;;     it is read, by %STORED-SEQ.
;;;;
;;;;   A stored position may be spelled as a float
;;;;     `5' and `5.0' are one value to JavaScript, and `Number.isSafeInteger'
;;;;     admits both, so a log holding `5.0' reads as the position 5 there.  This
;;;;     port's JSON reader keeps the two apart, so %STORED-SEQ normalizes a
;;;;     float that spells an integer back to one.  Refusing it would make the
;;;;     port unable to read a log it can parse.

(in-package #:eikonal.harness.native.session)

;;; ---------------------------------------------------------------------------
;;; Declarations (P5; see docs/type-conventions.md)
;;; ---------------------------------------------------------------------------
;;; The in-memory form is a vector of EVENT-SEQ positions; the stored form is a
;;; vector of numbers and `#(start end)' pairs, so only the reader's argument
;;; spells the general vector.  DECODE-SEQ-RANGES keeps its documented domain
;;; errors (SEQ-RANGES-*-ERROR) instead of a boundary CHECK-TYPE: a malformed
;;; stored array is the condition this module promises, not a TYPE-ERROR.

(declaim
 (ftype (function (vector) boolean) %strictly-increasing-p)
 (ftype (function (vector) (vector t)) encode-seq-ranges)
 (ftype (function (t) (or null event-seq)) %stored-seq)
 (ftype (function (t &optional integer) (vector t)) decode-seq-ranges))

(defun %strictly-increasing-p (values)
  "Whether VALUES is strictly increasing, which is the only order this encoding keeps.

A sequence that is not strictly increasing is not a source list a session log can
contain, so ENCODE-SEQ-RANGES stores it verbatim rather than refusing it: the
writer's job is to be lossless, and the reader is where the rule is enforced."
  (loop for index from 0 below (length values)
        always (or (zerop index)
                   (> (aref values index) (aref values (1- index))))))

(defun encode-seq-ranges (values)
  "Replace profitable consecutive runs of VALUES with inclusive pairs.

VALUES is a vector of source sequence numbers, already validated in memory.  A
run of three or more consecutive numbers becomes one pair, a run of one or two
stays as its own numbers — two numbers cost the same either way, so the pair
would buy nothing.  The answer is a vector of numbers and pairs, a lossless JSON
storage form."
  (unless (%strictly-increasing-p values)
    (return-from encode-seq-ranges (copy-seq values)))
  (let ((encoded (make-array 0 :adjustable t :fill-pointer 0))
        (length (length values)))
    (loop with start = 0
          while (< start length)
          do (let ((end start))
               (loop while (and (< (1+ end) length)
                                (= (aref values (1+ end)) (1+ (aref values end))))
                     do (incf end))
               (if (>= (- end start) 2)
                   (setf encoded
                         (%vector-push-extending encoded
                                                (vector (aref values start)
                                                        (aref values end))))
                   (loop for index from start to end
                         do (setf encoded
                                  (%vector-push-extending encoded (aref values index)))))
               (setf start (1+ end))))
    (copy-seq encoded)))

(defun %stored-seq (value)
  "VALUE as the sequence number it spells, or NIL when it spells none.

A JavaScript number has no integer/float split, so the original admits a stored
`5.0` as the sequence 5 — `Number.isSafeInteger(5.0)' is true — and this port's
JSON reader keeps `5' and `5.0` apart, so the value is normalized back to an
integer before the admission test.  Without that, a log this port can read as
JSON would be refused for holding a number that means a position exactly.

A number that spells no position is refused: a fraction, an infinity, a NaN, and
anything above the safe-integer bound, which is the boundary a JavaScript reader
would round."
  (let ((integer (cond ((integerp value) value)
                       ((and (floatp value)
                             (not (or (sb-ext:float-infinity-p value)
                                      (sb-ext:float-nan-p value)))
                             (= value (floor value)))
                        (floor value)))))
    (and integer (%safe-integer-p integer) integer)))

(defun decode-seq-ranges (value &optional (max-entries +max-safe-integer+))
  "Expand a stored source-sequence array back into the in-memory sequence list.

VALUE is the parsed storage value: a vector of numbers and `#(start end)' pairs.
MAX-ENTRIES is the largest list the owning event permits, which bounds a pair
before it is expanded rather than after — the original's reason for the bound is
that a two-element pair can name more events than the event it belongs to has.
The answer is a fresh vector of sequence numbers.

A bare entry is any number, and a number that does not spell a position is
refused by the rule about numbers — the original's branch test is `typeof entry
=== \"number\"', so a stored `5.5' is refused as an invalid sequence, not as a
malformed pair."
  (unless (%array-p value)
    (error 'seq-ranges-not-array-error))
  (let ((decoded (make-array 0 :adjustable t :fill-pointer 0))
        (has-range nil))
    (loop for entry across value
          do (cond
               ((numberp entry)
                (let ((seq (%stored-seq entry)))
                  (unless seq
                    (error 'seq-ranges-not-safe-integers-error))
                  (when (>= (length decoded) max-entries)
                    (error 'seq-ranges-exceeds-limit-error))
                  (setf decoded (%vector-push-extending decoded seq))))
               ((and (%array-p entry) (= (length entry) 2))
                (let ((start (%stored-seq (aref entry 0)))
                      (end (%stored-seq (aref entry 1))))
                  (unless start
                    (error 'seq-ranges-not-safe-integers-error))
                  (unless end
                    (error 'seq-ranges-not-safe-integers-error))
                  (when (< end start)
                    (error 'seq-ranges-reversed-error))
                  (when (> (1+ (- end start)) (- max-entries (length decoded)))
                    (error 'seq-ranges-range-exceeds-limit-error))
                  (loop for seq from start to end
                        do (setf decoded (%vector-push-extending decoded seq)))
                  (setf has-range t)))
               (t
                (error 'seq-ranges-malformed-entry-error))))
    (when (and has-range (not (%strictly-increasing-p decoded)))
      (error 'seq-ranges-not-increasing-error))
    (copy-seq decoded)))
