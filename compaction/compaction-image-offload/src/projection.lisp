;;;; projection.lisp --- the pure replay definition for image/offload
;;;;
;;;; Port of packages/compaction/compaction-image-offload/src/projection.ts.
;;;;
;;;; One `SessionMessageProjection' for the `image/offload' event type: atomic
;;;; validation and reconstruction shared by live sessions and detached replay.
;;;; The complete durable decision is validated before anything is returned, so a
;;;; rejected append leaves no partial application behind; a target names a
;;;; current surface node of a `user/message' or `tool/result', and its
;;;; `imageIndexes' are strictly increasing depth-first occurrence indices.
;;;;
;;;; The original augments `SessionEventMap' (through `declare module') with the
;;;; `image/offload' entry.  A Common Lisp port has no declaration merging, and
;;;; needs none here: `image/offload' is already a known event type in
;;;; EIKONAL.HARNESS.CORE.SESSION, listed in `+message-projection-event-types+'.  That list is
;;;; exactly why this package must exist: a surface fold that meets an
;;;; `image/offload' event with no interpreter registered refuses with
;;;; `projection-required-error', so the projection below is the plugin's required
;;;; contribution to every reader of such a log.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `ImageOffloadTarget' is a plist with a constructor and two readers
;;;;     A TypeScript interface has no runtime presence.  The durable value is a
;;;;     JSON object, which is a plist here, so MAKE-IMAGE-OFFLOAD-TARGET builds
;;;;     `(:seq … :image-indexes …)' and the two readers GETF out of it.  It has
;;;;     to stay a plist: the decision is stored through SESSION-APPEND's JSON
;;;;     boundary, which admits no other object shape.
;;;;   The exported projection value is built here
;;;;     `imageOffloadProjection' is the one value `projection.ts' exports, built
;;;;     at the end of this file from the interpreter above; `index.lisp' is the
;;;;     plugin that registers it, as upstream's `index.ts' is.  The original
;;;;     leaves the value where this file does and keeps only its plugin at the
;;;;     entry point.
;;;;   `Object.keys(x).length === 1' is a key count
;;;;     A plist's entry count is the test; `Object.keys' also refuses a symbol
;;;;     key, which a plist always names, so the count is the whole of what the
;;;;     original's length check decides here (see EIKONAL.HARNESS.UTIL.VALUES for why a
;;;;     symbol key is admitted).
;;;;   `Array.isArray' is %ARRAY-P
;;;;     A general vector is a JSON array; a string and a bit-vector are refused,
;;;;     being each their own JSON spelling.
;;;;   `isIndex' is %INDEX-P
;;;;     A non-negative safe integer.  Common Lisp has no `-0' for integers, and
;;;;     `-0.0' is a float, refused by `integerp' — the case the original's
;;;;     `Object.is(value, -0)' exists for cannot arise, and `-0.0' is refused as
;;;;     the non-integer it is.
;;;;   A bare `throw' is a condition class
;;;;     Eight refusals, all in `errors.lisp', each with the original's wording;
;;;;     the two that name a sequence number or an index carry it as a slot.
;;;;   The answer is an alist of `(seq . message)' pairs
;;;;     The original returns a JavaScript `Map' keyed by sequence number, whose
;;;;     insertion order the fold follows.  EIKONAL.HARNESS.CORE.SESSION's protocol is an
;;;;     alist, which preserves that order; the fresh table below is only the
;;;;     duplicate-target detector.

(in-package #:eikonal.harness.compaction.compaction-image-offload)

;;; ---------------------------------------------------------------------------
;;; The exact selection shape
;;; ---------------------------------------------------------------------------

(defun make-image-offload-target (seq image-indexes)
  "Build one exact input-image selection: the current message event and its
depth-first image indices.  SEQ is the message-producing event's sequence number
and IMAGE-INDEXES a nonempty vector of strictly increasing occurrence indices."
  (list :seq seq :image-indexes image-indexes))

(defun image-offload-target-seq (target)
  "The current message-producing event sequence TARGET names."
  (getf target :seq))

(defun image-offload-target-image-indexes (target)
  "The depth-first image occurrence indices TARGET selects."
  (getf target :image-indexes))

;;; ---------------------------------------------------------------------------
;;; The plist predicates and bounds this reader shares
;;; ---------------------------------------------------------------------------

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer a JavaScript reader represents exactly.
Same bound and same reason as EIKONAL.HARNESS.CORE.SESSION's; see that file.")

(defun %record-p (value)
  "Whether VALUE is a plist, which is what this port spells a JSON object with.

A non-empty proper even-length list qualifies.  NIL is false rather than the empty
object — that is EIKONAL.HARNESS.UTIL.JSON's keyword — and a general vector is a JSON array, so
both are refused along with every scalar."
  (and (consp value)
       (loop for tail = value then (cddr tail)
             do (cond ((null tail) (return t))
                      ((not (consp tail)) (return nil))
                      ((not (consp (cdr tail))) (return nil))))))

(defun %array-p (value)
  "Whether VALUE is a general vector, which is what this port spells a JSON array
with.  A string and a bit-vector are each their own JSON spelling, so neither is."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %plist-keys (plist)
  "The keys PLIST states, in order.  Reads keys rather than values, so a stated
key holding NIL is still seen."
  (loop for tail = plist then (cddr tail)
        while (consp tail)
        collect (car tail)))

(defun %key-count (plist)
  "How many entries PLIST states."
  (loop for tail = plist then (cddr tail)
        while (consp tail)
        count (car tail)))

(defun %index-p (value)
  "Whether VALUE is a non-negative safe integer, the canonical occurrence index
and sequence number a durable decision may carry."
  (and (integerp value)
       (<= 0 value +max-safe-integer+)))

(defun %events-at (events index)
  "The event at INDEX, or NIL when INDEX is outside EVENTS.

The original indexes a JavaScript array, which answers `undefined' for either end;
a Common Lisp vector signals, so the bound is tested here."
  (and (<= 0 index) (< index (length events)) (aref events index)))

;;; ---------------------------------------------------------------------------
;;; Atomic validation and reconstruction
;;; ---------------------------------------------------------------------------

(defun %project-image-offload (event context)
  "Validate EVENT's decision and reconstruct every selected message.

Answers an alist of `(seq . message)' pairs, keyed by the original
message-producing event sequences and in target order.  Signals a condition from
`errors.lisp' when the decision is malformed, names a duplicate or non-current
target, or names more images than a message carries."
  (let ((data (event-data event)))
    (unless (and (%record-p data)
                 (= 1 (%key-count data))
                 (%array-p (getf data :targets))
                 (plusp (length (getf data :targets))))
      (error 'image-offload-data-error))
    (let ((messages '())
          (nodes (projection-context-nodes context))
          (events (projection-context-events context))
          (base-seq (projection-context-base-seq context))
          (prior (projection-context-messages context)))
      (loop for target across (getf data :targets)
            do (progn
                 (unless (and (%record-p target)
                              (= 2 (%key-count target))
                              (%index-p (getf target :seq))
                              (%array-p (getf target :image-indexes))
                              (plusp (length (getf target :image-indexes))))
                   (error 'image-offload-target-shape-error))
                 (let ((seq (getf target :seq)))
                   (when (assoc seq messages)
                     (error 'image-offload-duplicate-seq-error :seq seq))
                   (unless (position seq nodes)
                     (error 'image-offload-not-current-node-error :seq seq))
                   (let ((source (%events-at events (- seq base-seq))))
                     (unless (and source
                                  (member (event-type source) '(:user/message :tool/result)))
                       (error 'image-offload-target-type-error :seq seq))
                     (let ((previous -1))
                       (loop for index across (getf target :image-indexes)
                             do (unless (and (%index-p index) (> index previous))
                                  (error 'image-offload-indexes-error))
                                (setf previous index)))
                     (let ((message
                             (multiple-value-bind (projected present)
                                 (gethash seq prior)
                               (if present
                                   projected
                                   (if (eq (event-type source) :user/message)
                                       (event-data source)
                                       (getf (event-data source) :message))))))
                       (setf messages
                             (nconc messages
                                    (list (cons seq
                                                (offload-message-images
                                                 message
                                                 (getf target :image-indexes)))))))))))
      messages)))

;;; ---------------------------------------------------------------------------
;;; The exported definition
;;; ---------------------------------------------------------------------------

(defparameter +image-offload-projection+
  (make-message-projection :image/offload #'%project-image-offload)
  "The `image/offload' message projection: validation and reconstruction of one
durable image-selection decision.

A session store registers this so the surface fold interprets `image/offload'
events instead of refusing them; the value is a constant definition, so a session
and a detached fold register the same one and cannot drift.  A DEFPARAMETER rather
than a DEFCONSTANT because Common Lisp compares a redefined constant by EQL and
the list this rebuilds on reload never is.")
