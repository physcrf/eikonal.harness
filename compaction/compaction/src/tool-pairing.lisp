;;;; tool-pairing.lisp --- balance over a session surface
;;;;
;;;; Port of `compaction/src/tool-pairing.ts'.  Compaction changes surface
;;;; positions, so a safe cut is derived from tool-call/result content in current
;;;; surface order rather than from step markers: a cut is balanced when no
;;;; unanswered tool call crosses it.  TOOL-PAIRING-BALANCED-BEFORE and
;;;; -AFTER answer the two cuts around one surface sequence.
;;;;
;;;; The fold is cached per session and per surface generation.  A surface of N
;;;; sequences has N + 1 cuts; extending the cache folds only the sequences not
;;;; yet seen, so a repeated query on an unchanged surface reads nothing, and a
;;;; replacement (a bumped generation) rebuilds from the empty-surface state.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   The cache is an SBCL weak hash table keyed by session
;;;;     `WeakMap<Session, BalanceCache>' is `(make-hash-table :test #'eq
;;;;     :weakness :key)': a session the caller drops is weak-keyed, and the weak
;;;;     value (a struct hanging off it) goes with it.
;;;;   The balance vector carries a fill pointer
;;;;     `cutBalanced' is indexed by position and appended as the fold advances,
;;;;     which an adjustable vector with a fill pointer does directly; INDEX-BY-SEQ
;;;;     stays an EQL table from sequence number to current position.
;;;;   A missing entry is a second value
;;;;     `Map.get' answers `undefined' for an absent key and a `0' position is a
;;;;     value, so every read here takes `gethash''s present-p rather than testing
;;;;     the value for NIL.
;;;;   `session.eventAt(seq)' is SESSION-AT, and the mismatch is explicit
;;;;     The original's `eventAt' answers `undefined' for a missing seq; SESSION-AT
;;;;     answers NIL.  Both the absent event and the event whose own seq differs
;;;;     from the queried one refuse with the original's wording.
;;;;   The refused entries are one condition class
;;;;     The three `throw new Error(…)' sites share TOOL-PAIRING-ERROR, whose
;;;;     report is the exact text the original threw (see errors.lisp).

(in-package #:eikonal.harness.compaction.compaction)

;;; ---------------------------------------------------------------------------
;;; The incremental balance state
;;; ---------------------------------------------------------------------------

(defstruct (balance-cache (:constructor %make-balance-cache))
  "One surface generation's incremental tool-pairing balance.

GENERATION is the surface rewrite generation this state describes.
CUT-BALANCED is an adjustable vector with a fill pointer holding the balance of
every cut in current order: `entry i' is the cut before surface sequence `i' and
the final entry the cut after the surface tail.
INDEX-BY-SEQ maps each folded sequence to its current surface position, which
indexes CUT-BALANCED.  IN-PROGRESS-TOOL-CALLS is the open-call count after the
processed surface tail."
  (generation 0 :type fixnum)
  (cut-balanced nil)
  (index-by-seq nil)
  (in-progress-tool-calls 0 :type fixnum))

(defvar *balance-caches* (make-hash-table :test #'eq :weakness :key)
  "Per-session tool-pairing balance state, weak-keyed by the session it describes.")

;;; ---------------------------------------------------------------------------
;;; Folding one surface tail
;;; ---------------------------------------------------------------------------

(defun %event-delta (event)
  "How EVENT changes the in-progress tool-call count.

An assistant message opens one call per tool-call block it carries, a tool result
closes exactly one, and every other event is neutral."
  (case (event-type event)
    (:assistant/message
     (let ((content (getf (getf (event-data event) :message) :content)))
       (loop for block across content
             count (eq (getf block :type) :tool-call))))
    (:tool/result -1)
    (otherwise 0)))

(defun %fresh-cut-vector ()
  "A cut vector for a rebuild: the single leading cut of an empty surface, balanced."
  (make-array 8 :adjustable t :fill-pointer 1 :initial-element t))

(defun %extend-cache (session cache seqs)
  "Fold the surface sequences not yet in CACHE into it, answering CACHE.

The unseen tail is validated before the live cache is mutated, so a corrupt
append cannot leave a partially advanced state behind — which is what lets the
next query retry the same tail rather than read a half-folded balance."
  (let* ((cuts (balance-cache-cut-balanced cache))
         (processed (1- (fill-pointer cuts)))
         (tail (subseq seqs processed))
         (in-progress (balance-cache-in-progress-tool-calls cache))
         (pending '()))
    (loop for seq across tail
          do (let ((event (session-at session seq)))
               (when (or (null event) (/= (event-seq event) seq))
                 (error 'tool-pairing-error
                        :message (format nil
                                         "tool-pairing balance: surface seq ~a has no matching session event (corrupt surface)"
                                         seq)))
               (incf in-progress (%event-delta event))
               (when (minusp in-progress)
                 (error 'tool-pairing-error
                        :message (format nil
                                         "tool-pairing balance: tool/result at surface seq ~a has no matching tool-call (corrupt surface)"
                                         seq)))
               (push (zerop in-progress) pending)))
    (loop for seq across tail
          for offset from 0
          do (setf (gethash seq (balance-cache-index-by-seq cache))
                   (+ processed offset)))
    (loop for balanced in (nreverse pending)
          do (vector-push-extend balanced cuts))
    (setf (balance-cache-in-progress-tool-calls cache) in-progress)
    cache))

(defun %balance-cache (session)
  "Answer balance state synchronized with SESSION's current surface.

A cache for another generation, for a surface whose entry count regressed, or
absent altogether is rebuilt from the empty-surface state; a cache behind a grown
surface is extended; an up-to-date cache is answered as it stands."
  (let* ((surface (session-surface session))
         (seqs (surface-manager-nodes surface))
         (generation (surface-manager-replace-generation surface))
         (cached (gethash session *balance-caches*)))
    (cond
      ((or (null cached)
           (/= (balance-cache-generation cached) generation)
           (> (1- (fill-pointer (balance-cache-cut-balanced cached))) (length seqs)))
       (let ((rebuilt (%extend-cache session
                                     (%make-balance-cache
                                      :generation generation
                                      :cut-balanced (%fresh-cut-vector)
                                      :index-by-seq (make-hash-table :test #'eq))
                                     seqs)))
         (setf (gethash session *balance-caches*) rebuilt)
         rebuilt))
      ((< (1- (fill-pointer (balance-cache-cut-balanced cached))) (length seqs))
       (%extend-cache session cached seqs))
      (t cached))))

(defun %cut-balance (cache seq offset)
  "Balance of the cut at SEQ's position plus OFFSET, refusing a foreign seq.

OFFSET is 0 for the cut before SEQ and 1 for the cut after it.  A SEQ outside
current surface membership refuses with the original's wording."
  (multiple-value-bind (index present) (gethash seq (balance-cache-index-by-seq cache))
    (let ((cuts (balance-cache-cut-balanced cache)))
      (if (and present (< (+ index offset) (fill-pointer cuts)))
          (aref cuts (+ index offset))
          (error 'tool-pairing-error
                 :message (format nil "tool-pairing balance: surface seq ~a not found" seq))))))

;;; ---------------------------------------------------------------------------
;;; The two edge checks
;;; ---------------------------------------------------------------------------

(defun tool-pairing-balanced-before (session seq)
  "Whether the cut immediately before a current surface sequence is balanced.

SEQ is an event sequence on SESSION's current surface.  Answers T when no
unanswered tool call crosses the cut.  Signals when SEQ is absent from the
current surface, a surface sequence has no matching log event, or a tool result
has no preceding open call."
  (%cut-balance (%balance-cache session) seq 0))

(defun tool-pairing-balanced-after (session seq)
  "Whether the cut immediately after a current surface sequence is balanced.

SEQ is an event sequence on SESSION's current surface.  Answers T when no
unanswered tool call crosses the cut.  Signals under the same conditions as
TOOL-PAIRING-BALANCED-BEFORE."
  (%cut-balance (%balance-cache session) seq 1))
