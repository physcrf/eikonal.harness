;;;; assembler.lisp --- incremental chunk-to-message assembly
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/assembler.ts).
;;;;
;;;; This is the single canonical assembly algorithm: the agent loop feeds it raw
;;;; chunks while logging them for replay fidelity, then reads the assembled
;;;; blocks, the usage, and the finish reason once the stream ends.  It is
;;;; tolerant of a delta-only protocol with no block boundaries, and it ignores
;;;; deltas that arrive for an index already closed, so a misbehaving adapter can
;;;; neither grow memory nor corrupt a completed block.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   A block tag prints as a keyword
;;;;     `cannot assemble incomplete block of type "video"` becomes the same
;;;;     message over a keyword, which PRIN1 writes as `:VIDEO`.  The tag
;;;;     vocabulary is this port's own, so it is spelled the CL way everywhere;
;;;;     only the rendering in a diagnostic changes.
;;;;
;;;;   A partial is a structure
;;;;     `PartialBlock` is mutable — every delta appends to it — so it is a
;;;;     DEFSTRUCT rather than the plist the public vocabulary uses.  It is
;;;;     private to this file and never escapes.
;;;;
;;;;   The index order is a fill-pointer vector
;;;;     `order: number[]` only ever grows at the end, which a vector with a fill
;;;;     pointer does without reallocating.
;;;;
;;;;   The finish reason defaults to a stop
;;;;     `finish` answers `{kind: 'stop'}` when no finish chunk arrived, so
;;;;     ASSEMBLER-FINISH is a function rather than a slot reader: the slot
;;;;     itself stays NIL so that ASSEMBLED can tell "no finish chunk" from an
;;;;     explicit stop, which is the distinction the replay alignment depends on.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; One block under construction
;;; ---------------------------------------------------------------------------

(defstruct (partial-block (:constructor %make-partial-block
                                         (&key block-type
                                               (text "")
                                               (tool-call-arguments ""))))
  "One block's accumulated deltas, before or after its close.

BLOCK is set by a :BLOCK-END chunk and is then authoritative: assembly returns it
rather than anything accumulated, and a later straggler for the same index is
dropped."
  block-type
  (text "" :type string)
  tool-call-id
  tool-call-name
  (tool-call-arguments "" :type string)
  block)

;;; ---------------------------------------------------------------------------
;;; The assembler
;;; ---------------------------------------------------------------------------

(defclass block-assembler ()
  ((partials :initform (make-hash-table :test #'eql) :reader %assembler-partials)
   (order :initform (make-array 4 :adjustable t :fill-pointer 0)
          :reader %assembler-order)
   (usage :initform nil :accessor %assembler-usage)
   (finish :initform nil :accessor %assembler-finish)
   (replay-state :initform nil :accessor %assembler-replay-state))
  (:documentation
   "Incrementally assembles raw stream chunks into blocks and a final message.

Feed chunks with ASSEMBLER-PUSH in stream order, then read ASSEMBLER-BLOCKS,
ASSEMBLER-USAGE, and ASSEMBLER-FINISH, or ASSEMBLER-INTERRUPTED-BLOCKS when a
cancellation cut the stream short.  Blocks come out in the order their indexes
were first seen."))

(defun make-block-assembler ()
  "Return a fresh assembler holding no chunks."
  (make-instance 'block-assembler))

(defun %assembler-ensure (assembler index block-type)
  "Return the partial for INDEX, creating one of BLOCK-TYPE when it is new.

A delta arriving for an index that never saw a block start creates the partial
here, which is how a delta-only protocol is tolerated."
  (let ((partials (%assembler-partials assembler)))
    (or (gethash index partials)
        (let ((partial (%make-partial-block :block-type block-type)))
          (setf (gethash index partials) partial)
          (vector-push-extend index (%assembler-order assembler))
          partial))))

(defun %assembler-must-get (assembler index)
  "The partial for INDEX, which the order invariant says exists.

The original keeps the same accessor for the same reason: a missing partial means
the two structures disagree, which is a bug in this file rather than a malformed
stream."
  (or (gethash index (%assembler-partials assembler))
      (error 'block-assembler-invariant-error :index index)))

(defun %assembler-assemble (partial index)
  "The block PARTIAL describes, completing it from its deltas when it is open.

A closed partial answers the block its :BLOCK-END carried.  An open text or
reasoning partial answers what accumulated; an open tool call answers the
accumulated arguments with a synthesized `call-<index>` id and an empty name when
the provider supplied neither.  Any other open tag cannot be assembled from
deltas and signals, which is what an adapter that opened a plugin-added block and
never closed it produces."
  (or (partial-block-block partial)
      (let ((block-type (partial-block-block-type partial)))
        (cond ((eq block-type :text)
               (list :type :text :text (partial-block-text partial)))
              ((eq block-type :reasoning)
               (list :type :reasoning :text (partial-block-text partial)))
              ((eq block-type :tool-call)
               (list :type :tool-call
                     :id (or (partial-block-tool-call-id partial)
                             (format nil "call-~a" index))
                     :name (or (partial-block-tool-call-name partial) "")
                     :arguments (partial-block-tool-call-arguments partial)))
              (t (error 'incomplete-block-type-error :block-type block-type))))))

(defun assembler-push (assembler chunk)
  "Feed one CHUNK into ASSEMBLER's state, in stream order.

A :BLOCK-START for an index that already has a partial is ignored, as is any
delta or :BLOCK-END for an index a :BLOCK-END already closed.  First close wins,
which is what keeps streamed output and the final assembled block in agreement."
  (let* ((chunk (decode-stream-chunk chunk))
         (type (stream-chunk-type chunk))
         (index (stream-chunk-index chunk)))
    (cond
      ((eq type :block-start)
       (unless (nth-value 1 (gethash index (%assembler-partials assembler)))
         (%assembler-ensure assembler index (stream-chunk-block-type chunk))))
      ((or (eq type :text-delta) (eq type :reasoning-delta))
       (let ((partial (%assembler-ensure assembler index
                                         (if (eq type :text-delta) :text :reasoning))))
         (unless (partial-block-block partial)
           (setf (partial-block-text partial)
                 (concatenate 'string (partial-block-text partial)
                              (stream-chunk-text chunk))))))
      ((eq type :tool-call-delta)
       (let ((partial (%assembler-ensure assembler index :tool-call)))
         (unless (partial-block-block partial)
           (setf (partial-block-tool-call-id partial) (stream-chunk-id chunk))
           (when (stream-chunk-name chunk)
             (setf (partial-block-tool-call-name partial) (stream-chunk-name chunk)))
           (setf (partial-block-tool-call-arguments partial)
                 (concatenate 'string (partial-block-tool-call-arguments partial)
                              (stream-chunk-arguments-delta chunk))))))
      ((eq type :block-end)
       (let* ((block (stream-chunk-block chunk))
              (partial (%assembler-ensure assembler index (content-block-type block))))
         (unless (partial-block-block partial)
           (setf (partial-block-block partial) block))))
      ((eq type :usage)
       (setf (%assembler-usage assembler) (stream-chunk-usage chunk)))
      ((eq type :finish)
       (setf (%assembler-finish assembler) (stream-chunk-reason chunk)
             (%assembler-replay-state assembler) (stream-chunk-replay-state chunk)))
      (t (eikonal.harness.util.values:assert-never chunk "BlockAssembler.push"))))
  (values))

;;; ---------------------------------------------------------------------------
;;; Reading the result
;;; ---------------------------------------------------------------------------

(defun assembler-finish (assembler)
  "The finish reason ASSEMBLER recorded, or (:KIND :STOP) when none arrived.

A stream that ended without a terminal chunk is read as a stop, which is what a
provider that simply finished sending produces."
  (or (%assembler-finish assembler) (list :kind :stop)))

(defun assembler-usage (assembler)
  "The usage ASSEMBLER recorded, or NIL when no usage chunk arrived."
  (%assembler-usage assembler))

(defun %assembler-assembled (assembler)
  "Return two values: the assembled blocks, and the replay envelope to publish.

The one shared keep/drop decision lives here, because max-token truncation drops
tool calls that cannot be executed safely and both the emitted blocks and the
replay metadata derive from it, so they cannot disagree.

An envelope whose per-block entries do not line up with the emitted blocks is
discarded whole: a partly pruned envelope would misattribute adapter metadata to
the wrong block.  An envelope carrying no per-block entries passes through
unchanged, because there is nothing to realign."
  (let* ((order (%assembler-order assembler))
         (all (loop for index across order
                    collect (%assembler-assemble (%assembler-must-get assembler index) index)))
         (kept (when (eq (finish-reason-kind (assembler-finish assembler)) :max-tokens)
                 (map 'vector (lambda (block) (not (eq (content-block-type block) :tool-call)))
                      all)))
         (blocks (if kept
                     (loop for block in all
                           for keep across kept
                           when keep collect block)
                     all))
         (envelope (%assembler-replay-state assembler))
         (entries (and envelope (replay-envelope-blocks envelope))))
    (cond ((null entries) (values (coerce blocks 'vector) envelope))
          ((/= (length entries) (length all)) (values (coerce blocks 'vector) nil))
          ((or (null kept) (= (length blocks) (length all)))
           (values (coerce blocks 'vector) envelope))
          (t (values (coerce blocks 'vector)
                     (list :response (replay-envelope-response envelope)
                           :blocks (coerce (loop for entry across entries
                                                 for keep across kept
                                                 when keep collect entry)
                                           'vector)))))))

(defun assembler-blocks (assembler)
  "Assemble every block ASSEMBLER has seen so far, in stream order.

One block per seen index, except that a max-token finish drops tool calls that
cannot be executed safely.  An open block assembles from its accumulated deltas;
an unknown block tag never closed by a :BLOCK-END signals."
  (nth-value 0 (%assembler-assembled assembler)))

(defun assembler-replay-state (assembler)
  "The replay metadata ASSEMBLER holds, pruned in step with ASSEMBLER-BLOCKS.

NIL when there is none, and also when the envelope's per-block entries do not
align with the emitted blocks."
  (nth-value 1 (%assembler-assembled assembler)))

(defun assembler-interrupted-blocks (assembler)
  "The prefix an interrupted stream can safely finalize, in stream order.

Closed and open text and reasoning blocks with non-whitespace content.  Tool calls
are omitted whether open or closed, because interruption precedes dispatch and
retaining one would require a fabricated result.  An open block of any other tag
is omitted too, which is also how it escapes the signal ASSEMBLER-BLOCKS would
raise for it."
  (let ((order (%assembler-order assembler))
        (result '()))
    (loop for index across order
          for partial = (%assembler-must-get assembler index)
          for block = (partial-block-block partial)
          for type = (if block (content-block-type block) (partial-block-block-type partial))
          when (or (eq type :text) (eq type :reasoning))
            do (let ((assembled (%assembler-assemble partial index)))
                 (when (and (member (content-block-type assembled) '(:text :reasoning))
                            (%has-non-whitespace (content-block-text assembled)))
                   (push assembled result))))
    (coerce (nreverse result) 'vector)))

(defun assembler-message (assembler &optional (source '(:kind :plugin :plugin "dsh-llm/assembler")))
  "The assembled assistant message over ASSEMBLER-BLOCKS.

SOURCE is the producer attribution, a plugin by default because assembly is what
this package did rather than what a model or a caller did."
  (create-message :assistant (assembler-blocks assembler) source))
