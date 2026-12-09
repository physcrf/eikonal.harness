;;;; output-retention.lisp --- bounded output with exact omission metadata
;;;;
;;;; Port of packages/util/output-retention/src/index.ts.
;;;;
;;;; The library owns only the mechanical question "what did we keep, what did
;;;; we omit?".  Tool-specific code still owns business semantics: file
;;;; grouping, line numbering, exit codes, spill files, and the model-facing
;;;; prose.  TRUNCATED means "the retainer dropped otherwise-available content
;;;; because of a budget", never "the upstream was incomplete".
;;;;
;;;; ITEM-RETAINER and TEXT-RETAINER are the only stateful pieces, and their
;;;; state is per-instance.  The original's `Uint8Array` is a (unsigned-byte 8)
;;;; vector here and its `undefined` is NIL.
;;;;
;;;; Plain data -- the omission metadata, a retainer's finished snapshot, and a
;;;; notice -- is a plist, which is the same shape a checkpoint would hold, with
;;;; accessors below for the fields a caller reads.  A push decision is two
;;;; values, KEPT and TRUNCATED.

(in-package #:eikonal.harness.util.output-retention)

;;; ---------------------------------------------------------------------------
;;; Budgets
;;; ---------------------------------------------------------------------------

(define-condition retention-error (error)
  ((message :initarg :message :reader retention-error-message))
  (:documentation
   "Signalled when a retention budget is not a non-negative integer.")
  (:report (lambda (condition stream)
             (write-string (retention-error-message condition) stream))))

(defun %assert-budget (value name)
  "Return VALUE, or signal unless it is a non-negative integer.

NAME names the field in the message, as the original's message does."
  (unless (and (integerp value) (not (minusp value)))
    (error 'retention-error
           :message (format nil "~a must be a non-negative integer" name)))
  value)

;;; ---------------------------------------------------------------------------
;;; Closed vocabularies (RH3.4/P8.2): the retainer kinds and the omission kinds
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.closed-set:define-closed-set +omission-kinds+ omission-kind-p
  (:none :exact :unknown))

(eikonal.harness.util.closed-set:define-closed-set +item-retention-kinds+
    item-retention-kind-p
  (:head))

(eikonal.harness.util.closed-set:define-closed-set +text-retention-kinds+
    text-retention-kind-p
  (:head :tail :head-tail))

(eikonal.harness.util.closed-set:define-closed-dispatch %omitted-clause
    (kind omitted unit) +omission-kinds+
  (:none "")
  (:exact (format nil "Omitted ~d ~(~a~)." (omitted-count omitted) unit))
  (:unknown (format nil "More ~(~a~) were omitted." unit)))

;;; ---------------------------------------------------------------------------
;;; Omission metadata
;;; ---------------------------------------------------------------------------

(defun omitted-kind (omitted)
  "The kind of OMITTED: :NONE, :EXACT, or :UNKNOWN."
  (getf omitted :kind))

(defun omitted-count (omitted)
  "How many units OMITTED dropped, or NIL when the kind is not :EXACT."
  (getf omitted :count))

(defun retained-items-items (retained)
  "The units RETAINED kept, in the order they were pushed."
  (getf retained :items))

(defun retained-items-truncated (retained)
  "Whether RETAINED omitted anything because of the item budget."
  (getf retained :truncated))

(defun retained-items-seen (retained)
  "How many units RETAINED observed, kept or not."
  (getf retained :seen))

(defun retained-items-kept (retained)
  "How many units RETAINED kept."
  (getf retained :kept))

(defun retained-items-omitted (retained)
  "RETAINED's omission metadata."
  (getf retained :omitted))

(defun retained-text-text (retained)
  "The retained text of RETAINED, safe to hand to a formatter."
  (getf retained :text))

(defun retained-text-truncated (retained)
  "Whether RETAINED omitted any byte because of the byte budget."
  (getf retained :truncated))

(defun retained-text-omitted-bytes (retained)
  "RETAINED's byte omission metadata."
  (getf retained :omitted-bytes))

(defun describe-omitted (omitted unit)
  "A neutral clause for OMITTED, or the empty string when nothing was omitted.

UNIT names the omitted quantity as a symbol, one of ITEMS, BYTES, CHARS, or
LINES.  The :UNKNOWN kind prints no count, because the caller did not supply
one."
  (%omitted-clause (omitted-kind omitted) omitted unit))

(defun format-retention-notice (notice recovery)
  "Join NOTICE's standardized omission clause with the tool's recovery guidance.

RECOVERY is called with NOTICE and returns the tool's own sentence, or the empty
string.  Either half may be empty and the two are joined with a single space."
  (let ((parts (remove "" (list (describe-omitted (getf notice :omitted)
                                                  (getf notice :unit))
                                (funcall recovery notice))
                       :test #'string=)))
    (format nil "~{~a~^ ~}" parts)))

;;; ---------------------------------------------------------------------------
;;; Item retainer
;;; ---------------------------------------------------------------------------

(defclass item-retainer ()
  ((max-items :initarg :max-items
              :reader item-retainer-max-items
              :documentation "How many units the retainer keeps.")
   (items :initform (make-array 0 :element-type t :adjustable t :fill-pointer 0)
          :reader item-retainer-items
          :documentation "The units kept, oldest first.")
   (seen :initform 0
         :accessor item-retainer-seen
         :documentation "How many units were offered.")
   (omitted-count :initform 0
                  :accessor item-retainer-omitted-count
                  :documentation "How many units were dropped."))
  (:documentation
   "Bounds an ordered stream of logical units, keeping the first MAX-ITEMS.

Grouping, sorting, path mapping, and per-unit preview truncation stay outside
the retainer: it counts and keeps, nothing more."))

(eikonal.harness.util.closed-set:define-closed-dispatch %make-item-retainer
    (kind strategy) +item-retention-kinds+
  (:head
   (%assert-budget (getf strategy :max-items) "maxItems")
   (make-instance 'item-retainer :max-items (getf strategy :max-items))))

(defun make-item-retainer (strategy)
  "Build an item retainer from STRATEGY, a plist (:kind :head :max-items N).

:HEAD is the only strategy in v1, so it is the only :KIND accepted.  A budget
that is not a non-negative integer signals RETENTION-ERROR."
  (%make-item-retainer (getf strategy :kind) strategy))

(defun item-retainer-push (retainer item)
  "Offer one unit to RETAINER.

Returns two values: whether ITEM was kept, and whether RETAINER has omitted
anything yet.  Callers keep pushing every observed unit, so the final omitted
count is exact.  The truncated value is NIL while nothing has been dropped,
which is why a caller below the cap always sees NIL."
  (incf (item-retainer-seen retainer))
  (if (< (fill-pointer (item-retainer-items retainer))
         (item-retainer-max-items retainer))
      (progn
        (vector-push-extend item (item-retainer-items retainer))
        (values t nil))
      (progn
        (incf (item-retainer-omitted-count retainer))
        (values nil t))))

(defun item-retainer-finish (retainer)
  "Finalize RETAINER and report what it kept and omitted.

Returns a plist (:items #(...) :truncated BOOL :seen N :kept N :omitted
METADATA).  The items are a fresh vector, so a later push cannot disturb a
snapshot a caller still holds."
  (let* ((items (subseq (item-retainer-items retainer) 0))
         (omitted-count (item-retainer-omitted-count retainer))
         (truncated (plusp omitted-count)))
    (list :items items
          :truncated truncated
          :seen (item-retainer-seen retainer)
          :kept (length items)
          :omitted (if truncated
                       (list :kind :exact :count omitted-count)
                       (list :kind :none)))))

;;; ---------------------------------------------------------------------------
;;; Octets
;;; ---------------------------------------------------------------------------

(defun %encode (string)
  "STRING's UTF-8 octets."
  (sb-ext:string-to-octets string :external-format :utf-8))

(defun %decode (octets)
  "Decode OCTETS as UTF-8, replacing a malformed sequence with U+FFFD.

The replacement keeps a boundary the trimmer chose to leave alone from
signalling, and matches the original's non-fatal TextDecoder."
  (sb-ext:octets-to-string
   octets :external-format (list :utf-8 :replacement (code-char #xfffd))))

(defun %concat (chunks)
  "CHUNKS' octets as one contiguous vector."
  (let* ((length (loop for chunk in chunks sum (length chunk)))
         (out (make-array length :element-type '(unsigned-byte 8)))
         (offset 0))
    (dolist (chunk chunks out)
      (replace out chunk :start1 offset)
      (incf offset (length chunk)))))

(defun %trim-trailing-partial-utf8 (octets)
  "Drop a trailing incomplete UTF-8 sequence from OCTETS.

Walks back over continuation bytes (10xxxxxx) to the lead byte; when fewer
octets follow it than the lead byte's length declares, the sequence is
incomplete and is trimmed.  A complete tail, a run too long to be a valid lead,
or a run with no lead in reach is returned untouched, leaving any genuinely
malformed interior to the decoder."
  (let ((index (1- (length octets))))
    ;; Continuation bytes are 10xxxxxx; scan back at most three (the longest
    ;; sequence is four), and the loop guard keeps the reads in range.
    (loop while (and (>= index 0)
                     (= (logand (aref octets index) #xc0) #x80)
                     (<= (- (length octets) index) 3))
          do (decf index))
    (if (minusp index)
        octets
        (let* ((lead (aref octets index))
               (expected (cond ((< lead #x80) 1)
                               ((< lead #xe0) 2)
                               ((< lead #xf0) 3)
                               ((< lead #xf8) 4)
                               ;; Not a lead byte at all (0xF8 and above): leave it
                               ;; for the decoder.  A stray continuation byte is
                               ;; below 0xE0, so it lands in the two-byte arm;
                               ;; this arm is the invalid-lead guard.
                               (t 0))))
          (if (or (zerop expected)
                  (>= (- (length octets) index) expected))
              octets
              (subseq octets 0 index))))))

(defun %trim-leading-continuation-utf8 (octets)
  "Drop OCTETS' leading continuation bytes (10xxxxxx).

A suffix cut then starts on a lead or ASCII byte instead of mid-codepoint."
  (let ((index 0)
        (length (length octets)))
    (loop while (and (< index length)
                     (= (logand (aref octets index) #xc0) #x80))
          do (incf index))
    (subseq octets index)))

;;; ---------------------------------------------------------------------------
;;; A bounded FIFO of octets
;;; ---------------------------------------------------------------------------

(defstruct (%octet-queue (:constructor %make-octet-queue ()))
  "A FIFO of octet vectors, and the total octets they hold."
  (chunks nil :type list) ; in order, oldest first
  (tail nil)              ; the last cons of CHUNKS, so appending is constant time
  (held 0 :type (integer 0))) ; total octets across CHUNKS

(defun %queue-append (queue octets)
  "Add OCTETS after QUEUE's last chunk and return QUEUE."
  (let ((cell (list octets))
        (tail (%octet-queue-tail queue)))
    (if tail
        (setf (cdr tail) cell)
        (setf (%octet-queue-chunks queue) cell))
    (setf (%octet-queue-tail queue) cell)
    (incf (%octet-queue-held queue) (length octets))
    queue))

(defun %queue-drop-front (queue)
  "Remove QUEUE's oldest chunk and return QUEUE."
  (let ((octets (pop (%octet-queue-chunks queue))))
    (unless (%octet-queue-chunks queue)
      (setf (%octet-queue-tail queue) nil))
    (decf (%octet-queue-held queue) (length octets))
    queue))

(defun %queue-trim-front (queue count)
  "Drop the first COUNT octets of QUEUE's oldest chunk and return QUEUE."
  (let ((octets (car (%octet-queue-chunks queue))))
    (setf (car (%octet-queue-chunks queue)) (subseq octets count))
    (decf (%octet-queue-held queue) count)
    queue))

(defun %queue-octets (queue)
  "QUEUE's octets as one contiguous vector."
  (%concat (%octet-queue-chunks queue)))

;;; ---------------------------------------------------------------------------
;;; Text retainer
;;; ---------------------------------------------------------------------------

(defclass text-retainer ()
  ((prefix-cap :initarg :prefix-cap
               :reader text-retainer-prefix-cap
               :documentation "How many leading octets are kept.")
   (suffix-cap :initarg :suffix-cap
               :reader text-retainer-suffix-cap
               :documentation "How many trailing octets are kept.")
   (prefix :initform (%make-octet-queue)
           :reader text-retainer-prefix
           :documentation "The leading octets taken so far.")
   (suffix :initform (%make-octet-queue)
           :reader text-retainer-suffix
           :documentation "The trailing octets, the older chunks dropped.")
   (total :initform 0
          :accessor text-retainer-total
          :documentation "How many octets were offered."))
  (:documentation
   "Bounds a byte-oriented text stream, keeping a prefix, a suffix, or both.

All three strategies share one prefix/suffix accumulator: :HEAD is prefix-only,
:TAIL is suffix-only, :HEAD-TAIL is both.  Caps and omitted counts are BYTE
counts, and the retainer holds at most PREFIX-CAP + SUFFIX-CAP + one chunk in
memory, so a large stream does not accumulate unbounded."))

(eikonal.harness.util.closed-set:define-closed-dispatch %make-text-retainer
    (kind strategy) +text-retention-kinds+
  (:head
   (%assert-budget (getf strategy :max-bytes) "maxBytes")
   (make-instance 'text-retainer
                  :prefix-cap (getf strategy :max-bytes) :suffix-cap 0))
  (:tail
   (%assert-budget (getf strategy :max-bytes) "maxBytes")
   (make-instance 'text-retainer
                  :prefix-cap 0 :suffix-cap (getf strategy :max-bytes)))
  (:head-tail
   (%assert-budget (getf strategy :head-bytes) "headBytes")
   (%assert-budget (getf strategy :tail-bytes) "tailBytes")
   (make-instance 'text-retainer
                  :prefix-cap (getf strategy :head-bytes)
                  :suffix-cap (getf strategy :tail-bytes))))

(defun make-text-retainer (strategy)
  "Build a text retainer from STRATEGY, a plist naming one strategy.

(:kind :head :max-bytes N) keeps the first N octets, (:kind :tail :max-bytes N)
the last N, and (:kind :head-tail :head-bytes H :tail-bytes T) keeps a stable
prefix and suffix while omitting the middle.  A budget that is not a
non-negative integer signals RETENTION-ERROR."
  (%make-text-retainer (getf strategy :kind) strategy))

(defun %omitted-at (retainer total)
  "Octets omitted once TOTAL octets have been seen.

TOTAL - kept prefix - kept suffix, computed the same way FINISH does, so a push
and a finish never disagree."
  (let* ((prefix-len (min total (text-retainer-prefix-cap retainer)))
         (suffix-len (min (- total prefix-len)
                          (text-retainer-suffix-cap retainer))))
    (- total prefix-len suffix-len)))

(defun text-retainer-push (retainer chunk)
  "Offer one chunk to RETAINER.

CHUNK is an octet vector or a string encoded as UTF-8.  Returns two values:
whether every octet of CHUNK was kept, and whether RETAINER has omitted any byte
yet.  A chunk that straddles a cap is not fully kept even though part of it is."
  (let* ((octets (if (stringp chunk) (%encode chunk) chunk))
         (before (text-retainer-total retainer))
         (after (+ before (length octets))))
    (setf (text-retainer-total retainer) after)

    ;; Prefix: take only up to the cap; the rest of this chunk is not prefixed.
    (let* ((prefix (text-retainer-prefix retainer))
           (room (- (text-retainer-prefix-cap retainer)
                    (%octet-queue-held prefix)))
           (take (max 0 (min room (length octets)))))
      (when (plusp take)
        (%queue-append prefix (subseq octets 0 take))))

    ;; Suffix: append the whole chunk, then drop whole leading chunks that have
    ;; fully slid out of the last SUFFIX-CAP octets, so memory stays bounded.
    (let ((suffix (text-retainer-suffix retainer))
          (suffix-cap (text-retainer-suffix-cap retainer)))
      (when (plusp suffix-cap)
        (%queue-append suffix octets)
        (loop while (and (%octet-queue-chunks suffix)
                         (>= (- (%octet-queue-held suffix)
                                (length (car (%octet-queue-chunks suffix))))
                             suffix-cap))
              do (%queue-drop-front suffix))
        ;; The oldest chunk can still hold octets before the window -- a single
        ;; chunk larger than it is kept whole by the loop above -- so trim them
        ;; and keep the accumulator bounded by the cap.
        (when (> (%octet-queue-held suffix) suffix-cap)
          (%queue-trim-front suffix (- (%octet-queue-held suffix) suffix-cap)))))

    (values (not (> (%omitted-at retainer after) (%omitted-at retainer before)))
            (plusp (%omitted-at retainer after)))))

(defun text-retainer-finish (retainer)
  "Finalize RETAINER and report the retained text and the omitted byte count.

Returns a plist (:text STRING :truncated BOOL :omitted-bytes METADATA).  Each
cut is trimmed to a UTF-8 boundary, so the text never carries a replacement
character the cut itself introduced, and the count is measured against the bytes
actually returned rather than the pre-trim budget."
  (let* ((total (text-retainer-total retainer))
         (prefix-len (min total (text-retainer-prefix-cap retainer)))
         (suffix-len (min (- total prefix-len)
                          (text-retainer-suffix-cap retainer)))
         (prefix (%queue-octets (text-retainer-prefix retainer)))
         (suffix (%queue-octets (text-retainer-suffix retainer)))
         (suffix (subseq suffix (- (length suffix) suffix-len)))
         (budget-omitted (%omitted-at retainer total))
         ;; With nothing omitted by budget, prefix and suffix are adjacent
         ;; slices of one stream, so a codepoint may span the artificial split
         ;; and the whole must be decoded as one buffer.  Only a real gap makes
         ;; each side a true cut, which is when a codepoint must not be
         ;; reconstructed across it.
         (kept-prefix (if (plusp budget-omitted)
                          (%trim-trailing-partial-utf8 prefix)
                          prefix))
         (kept-suffix (if (plusp budget-omitted)
                          (%trim-leading-continuation-utf8 suffix)
                          suffix))
         (text (if (plusp budget-omitted)
                   (concatenate 'string (%decode kept-prefix) (%decode kept-suffix))
                   (%decode (%concat (list prefix suffix)))))
         ;; Measured against the bytes actually returned: a boundary trim drops
         ;; partial-codepoint octets too, so a count from the budget alone would
         ;; overstate what was kept.
         (omitted (- total (length kept-prefix) (length kept-suffix)))
         (truncated (plusp omitted)))
    (list :text text
          :truncated truncated
          :omitted-bytes (if truncated
                             (list :kind :exact :count omitted)
                             (list :kind :none)))))
