;;;; image-offload.lisp --- selecting and recording the oldest retained images
;;;;
;;;; Port of packages/compaction/compaction-image-offload/src/image-offload.ts.
;;;;
;;;; OFFLOAD-OLDEST-IMAGES records one decision omitting the oldest retained
;;;; input-image occurrences, in current model-request order.  Assistant nodes and
;;;; any other non-message node are skipped; image indices count every occurrence,
;;;; including previously offloaded ones, within each message; and only the
;;;; selected span of source events is walked.  It answers whether any occurrence
;;;; remained to offload, appending nothing when none did.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `session.eventAt(seq)!' is SESSION-AT, and an absent position is skipped
;;;;     The original's non-null assertion throws on a position the log does not
;;;;     hold.  SESSION-AT answers NIL there, which reads as an event type that is
;;;;     neither `user/message' nor `tool/result', so the node is skipped rather
;;;;     than dereferenced.  A caller passing a current surface node — the only
;;;;     caller this function has — never reaches the difference.
;;;;   `deriveEventMessage(event)!' is SESSION-DERIVE-EVENT-MESSAGE
;;;;     The same reader, and the same non-null assertion dropped: a `user/message'
;;;;     or `tool/result' event always derives a message, so the answer is used as
;;;;     it stands.
;;;;   Arrays are general vectors
;;;;     `sourceEventSeqs' and `targets' are vectors; an empty target list is
;;;;     tested with `plusp' rather than `length === 0', and the collected indices
;;;;     are coerced to a vector at the target that carries them.
;;;;   `append('image/offload', { targets })' is SESSION-APPEND
;;;;     The event's payload is `(:targets …)', the plist a JSON object is spelled
;;;;     with; the durable write path then applies IMAGE-OFFLOAD-ERROR's
;;;;     validation through the registered projection.

(in-package #:eikonal.harness.compaction.compaction-image-offload)

;;; ---------------------------------------------------------------------------
;;; The depth-first occurrence collector
;;; ---------------------------------------------------------------------------

(defun %collect-unoffloaded-indexes (content count)
  "Answer the depth-first indices of the first COUNT retained image occurrences
in CONTENT, and the count left.

COUNT is decremented as occurrences are selected, and the walk stops as soon as it
reaches zero.  Every image occurrence advances the running index, nested
tool-result images included and already offloaded images included, which is what
keeps the indices comparable across successive decisions."
  (let ((indexes '())
        (image-index 0)
        (remaining count))
    (labels ((visit (blocks)
               (loop for block across blocks
                     do (when (zerop remaining) (return))
                        (cond
                          ((eq (getf block :type) :image)
                           (unless (eq (getf block :offloaded) t)
                             (setf indexes (nconc indexes (list image-index)))
                             (decf remaining))
                           (incf image-index))
                          ((eq (getf block :type) :tool-result)
                           (visit (getf block :content)))))))
      (visit content))
    (values indexes remaining)))

;;; ---------------------------------------------------------------------------
;;; Recording one decision
;;; ---------------------------------------------------------------------------

(defun offload-oldest-images (session source-event-seqs count)
  "Record one decision omitting the oldest retained input-image occurrences.

SESSION is the session whose next request applies the decision, SOURCE-EVENT-SEQS
the input message events in the failed request's order, and COUNT the additional
retained occurrences the adapter needs omitted.  Assistant nodes and every other
non-message node are skipped, and a message with no retained occurrence
contributes no target.

Answers T when any occurrence remained to offload, in which case the
`image/offload' decision has been appended to SESSION, and NIL when none did, in
which case nothing is appended."
  (let ((targets '()))
    (loop for seq across source-event-seqs
          while (plusp count)
          do (let ((event (session-at session seq :decode nil)))
               (when (member (event-type event) '(:user/message :tool/result))
                 (let ((message (session-derive-event-message session event)))
                   (multiple-value-bind (indexes remaining)
                       (%collect-unoffloaded-indexes (getf message :content) count)
                     (setf count remaining)
                     (when indexes
                       (setf targets
                             (nconc targets
                                    (list (make-image-offload-target
                                           seq (coerce indexes 'vector)))))))))))
    (when targets
      (session-append session :image/offload (list :targets (coerce targets 'vector)))
      t)))
