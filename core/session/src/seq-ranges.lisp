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
;;;;     numbers — refused by `DSH.UTIL.VALUES', which is the right refusal but
;;;;     the wrong error to reach a reader with.
;;;;
;;;;   A decoded entry is admitted one at a time
;;;;     The original's `assertSeq' is a TypeScript assertion function that
;;;;     narrows its argument's type in place; here each entry is checked by
;;;;     %SAFE-INTEGER-P where it is read.

(in-package #:dsh.core.session)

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

(defun decode-seq-ranges (value &optional (max-entries +max-safe-integer+))
  "Expand a stored source-sequence array back into the in-memory sequence list.

VALUE is the parsed storage value: a vector of numbers and `#(start end)' pairs.
MAX-ENTRIES is the largest list the owning event permits, which bounds a pair
before it is expanded rather than after — the original's reason for the bound is
that a two-element pair can name more events than the event it belongs to has.
The answer is a fresh vector of sequence numbers."
  (unless (%array-p value)
    (error "sourceEventSeqs must be an array"))
  (let ((decoded (make-array 0 :adjustable t :fill-pointer 0))
        (has-range nil))
    (loop for entry across value
          do (cond
               ((integerp entry)
                (unless (%safe-integer-p entry)
                  (error "sourceEventSeqs must contain non-negative safe integers"))
                (when (>= (length decoded) max-entries)
                  (error "sourceEventSeqs exceeds its event sequence"))
                (setf decoded (%vector-push-extending decoded entry)))
               ((and (%array-p entry) (= (length entry) 2))
                (let ((start (aref entry 0))
                      (end (aref entry 1)))
                  (unless (%safe-integer-p start)
                    (error "sourceEventSeqs must contain non-negative safe integers"))
                  (unless (%safe-integer-p end)
                    (error "sourceEventSeqs must contain non-negative safe integers"))
                  (when (< end start)
                    (error "sourceEventSeqs ranges require start <= end"))
                  (when (> (1+ (- end start)) (- max-entries (length decoded)))
                    (error "sourceEventSeqs range exceeds its event sequence"))
                  (loop for seq from start to end
                        do (setf decoded (%vector-push-extending decoded seq)))
                  (setf has-range t)))
               (t
                (error "sourceEventSeqs range entries must be [start, end] pairs"))))
    (when (and has-range (not (%strictly-increasing-p decoded)))
      (error "sourceEventSeqs ranges must be strictly increasing"))
    (copy-seq decoded)))
