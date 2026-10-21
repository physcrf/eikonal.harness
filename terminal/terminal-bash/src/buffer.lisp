;;;; buffer.lisp --- the bounded scrollback, and the UTF-8 accounting it needs
;;;;
;;;; Port of the `BoundedTextBuffer' class and the `utf8Tail' helper in
;;;; `terminal/terminal-bash/src/session.ts', plus this file's own UTF-8 byte
;;;; measure.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   UTF-16 code units are not a thing here, so the rope is not either
;;;;     The original is a rope of UTF-16 `string' fragments with three pieces of
;;;;     bookkeeping a JavaScript string forces: a coalescing rule
;;;;     (`COALESCED_CHUNK_UNITS') so a per-chunk append does not build one
;;;;     enormous cons, a copy-on-coalesce so a small suffix cannot retain a large
;;;;     input's backing store, and surrogate-pair repair because concatenating two
;;;;     lone halves of a pair turns three plus three bytes into four.  A Common
;;;;     Lisp string is a vector of characters, so a single adjustable string with
;;;;     a head index is the same structure without any of the three: appends are
;;;;     amortized, the retained region is copied out only when it is read, and a
;;;;     character's UTF-8 width is a property of the character.  What survives is
;;;;     what the original's tests actually measure — the retained tail, the byte
;;;;     and line caps, and the sticky `truncated' flag.
;;;;   `truncated' is a predicate
;;;;     `get truncated()' becomes BOUNDED-TEXT-BUFFER-TRUNCATED-P, because a
;;;;     Common Lisp reader is a function and a `-P' suffix is how this port spells
;;;;     a predicate whose name would otherwise read as a noun.
;;;;   The eviction loop is per character, as upstream's is
;;;;     `advance(paired ? 2 : 1)' moves one code point; the port moves one
;;;;     character.  Both keep the invariant that nothing is evicted while the caps
;;;;     still hold, so an append that fits costs a comparison and nothing else.
;;;;   The compaction threshold is a fraction of the retained length
;;;;     `head.start >= head.text.length / 2' decides when the front chunk's
;;;;     discarded prefix is worth copying away.  The retained region here is the
;;;;     whole buffer, so the same rule is `start >= (length / 2)', which is what
;;;;     keeps the copy amortized over the text it discards.

(in-package #:eikonal.harness.terminal.terminal-bash)

;;; ---------------------------------------------------------------------------
;;; UTF-8 measurement
;;; ---------------------------------------------------------------------------

(defun utf8-length-of-char (character)
  "How many UTF-8 octets CHARACTER encodes to.

A lone surrogate counts three, which is what a JavaScript string holding one
counts; a Common Lisp decoder never produces one, so the case only arises for a
caller that hands the buffer text no decoder made."
  (let ((code (char-code character)))
    (cond ((< code #x80) 1)
          ((< code #x800) 2)
          ((< code #x10000) 3)
          (t 4))))

(defun utf8-length (text)
  "How many UTF-8 octets TEXT encodes to."
  (let ((total 0))
    (loop for character across text
          do (incf total (utf8-length-of-char character)))
    total))

(defun utf8-tail (text max-bytes)
  "The longest suffix of TEXT whose UTF-8 encoding fits MAX-BYTES.

Answers (VALUES TAIL TRUNCATED), where TRUNCATED says TEXT was cut.  Whole
characters only, counted from the end, which is the original's `utf8Tail' and its
`Array.from' iteration: a caller that asks for fewer bytes than the last
character needs gets nothing rather than half a character."
  (let ((total (utf8-length text)))
    (if (<= total max-bytes)
        (values text nil)
        (let ((index (length text))
              (bytes 0))
          (loop while (plusp index)
                do (let ((width (utf8-length-of-char (char text (1- index)))))
                     (when (> (+ bytes width) max-bytes) (return))
                     (incf bytes width)
                     (decf index)))
          (values (subseq text index) t)))))

;;; ---------------------------------------------------------------------------
;;; The buffer
;;; ---------------------------------------------------------------------------

(defclass bounded-text-buffer ()
  ((max-bytes :initarg :max-bytes :reader bounded-text-buffer-max-bytes)
   (max-lines :initarg :max-lines :initform nil :reader bounded-text-buffer-max-lines)
   (text :initarg :text :initform nil :accessor %buffer-text)
   (start :initform 0 :accessor %buffer-start)
   (bytes :initform 0 :accessor %buffer-bytes)
   (newlines :initform 0 :accessor %buffer-newlines)
   (dropped :initform nil :accessor %buffer-dropped)
   (lock :initform (eikonal.harness.threads:make-mutex :name "terminal-bash bounded text buffer")
         :reader %buffer-lock))
  (:documentation
   "Text retained under a byte cap and an optional line cap, oldest text first.

BYTES and NEWLINES are the retained region's own accounting and START is where
that region begins, so an append is amortized constant work and an eviction is
one character.  DROPPED is sticky: once anything has been evicted it stays true
until CONSUME clears the buffer, which is the fact a caller reads as
`truncated'.

The reader thread appends this session's output while a caller thread snapshots
it, so every public operation holds LOCK; the internal helpers assume it is
already held and must not be called from outside."))

(defun make-bounded-text-buffer (&key max-bytes max-lines)
  "A buffer retaining at most MAX-BYTES UTF-8 octets and MAX-LINES newlines."
  (make-instance 'bounded-text-buffer
                 :max-bytes max-bytes
                 :max-lines max-lines
                 :text (make-array 128 :element-type (array-element-type "")
                                       :adjustable t :fill-pointer 0)))

(defun %buffer-empty-p-locked (buffer)
  "Whether BUFFER retains no text, with LOCK already held."
  (= (%buffer-start buffer) (fill-pointer (%buffer-text buffer))))

(defun bounded-text-buffer-truncated-p (buffer)
  "Whether BUFFER has dropped anything since it was last consumed."
  (eikonal.harness.threads:with-mutex ((%buffer-lock buffer))
    (%buffer-dropped buffer)))

(defun bounded-text-buffer-empty-p (buffer)
  "Whether BUFFER currently retains no text at all."
  (eikonal.harness.threads:with-mutex ((%buffer-lock buffer))
    (%buffer-empty-p-locked buffer)))

(defun bounded-text-buffer-append (buffer text)
  "Append TEXT to BUFFER, evicting the oldest text until both caps hold.

An empty TEXT is a no-op, which is the original's own early return."
  (unless (zerop (length text))
    (eikonal.harness.threads:with-mutex ((%buffer-lock buffer))
      (let ((vector (%buffer-text buffer)))
        (loop for character across text
              do (vector-push-extend character vector)
                 (incf (%buffer-bytes buffer) (utf8-length-of-char character))
                 (when (char= character #\Newline)
                   (incf (%buffer-newlines buffer))))
        (let ((max-lines (bounded-text-buffer-max-lines buffer)))
          (loop while (and (not (%buffer-empty-p-locked buffer))
                           (or (> (%buffer-bytes buffer)
                                  (bounded-text-buffer-max-bytes buffer))
                               (and max-lines (>= (%buffer-newlines buffer) max-lines))))
                do (%buffer-evict-one buffer)))
        (%buffer-compact buffer))))
  nil)

(defun %buffer-evict-one (buffer)
  "Drop BUFFER's oldest character and its accounting."
  (let* ((vector (%buffer-text buffer))
         (character (aref vector (%buffer-start buffer))))
    (decf (%buffer-bytes buffer) (utf8-length-of-char character))
    (when (char= character #\Newline)
      (decf (%buffer-newlines buffer)))
    (incf (%buffer-start buffer))
    (setf (%buffer-dropped buffer) t)))

(defun %buffer-compact (buffer)
  "Move BUFFER's retained region to the front once half of it is discarded.

Without this the vector grows without bound under a steady append-and-evict
stream; copying only after at least half is discarded keeps the work amortized
over the text it reclaims, which is the original's own rule for its front chunk."
  (let* ((vector (%buffer-text buffer))
         (fill (fill-pointer vector))
         (start (%buffer-start buffer)))
    (when (>= start (floor fill 2))
      (let ((remaining (- fill start)))
        (when (plusp remaining)
          (replace vector vector :start1 0 :start2 start :end2 fill))
        (setf (fill-pointer vector) remaining
              (%buffer-start buffer) 0))))
  nil)

(defun %buffer-snapshot-locked (buffer)
  "BUFFER's retained text, oldest first, with LOCK already held."
  (subseq (%buffer-text buffer) (%buffer-start buffer) (fill-pointer (%buffer-text buffer))))

(defun bounded-text-buffer-snapshot (buffer)
  "BUFFER's retained text, oldest first, as one fresh string."
  (eikonal.harness.threads:with-mutex ((%buffer-lock buffer))
    (%buffer-snapshot-locked buffer)))

(defun bounded-text-buffer-look (buffer)
  "Answer BUFFER's retained text and truncation flag WITHOUT emptying it.

Answers `(:DELTA TEXT :TRUNCATED BOOLEAN)', the shape the operation's own output
buffer is read in.  The original separates the two: `settle' takes a `snapshot' and
only `readOutput' consumes, so a caller that reads the operation after `done' still
sees the increment settlement published."
  (eikonal.harness.threads:with-mutex ((%buffer-lock buffer))
    (list :delta (%buffer-snapshot-locked buffer)
          :truncated (%buffer-dropped buffer))))

(defun bounded-text-buffer-consume (buffer)
  "Answer BUFFER's retained text and truncation flag, then empty it.

Answers `(:DELTA TEXT :TRUNCATED BOOLEAN)', the shape the operation's own output
buffer is read in."
  (eikonal.harness.threads:with-mutex ((%buffer-lock buffer))
    (let ((text (%buffer-snapshot-locked buffer))
          (truncated (%buffer-dropped buffer)))
      (setf (fill-pointer (%buffer-text buffer)) 0
            (%buffer-start buffer) 0
            (%buffer-bytes buffer) 0
            (%buffer-newlines buffer) 0
            (%buffer-dropped buffer) nil)
      (list :delta text :truncated truncated))))
