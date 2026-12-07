;;;; references.lisp --- explicit local-coordinate remapping
;;;;
;;;; Port of packages/session/session-format-v2-to-v3/src/references.ts.
;;;;
;;;; A promotion inserts generated events, so every sequence number a promoted
;;;; event cites into its own artifact has to move with it.  This file remaps
;;;; exactly the references the format audits — a command's source event, a
;;;; compaction's shadowed range and list, a title's cited messages, an
;;;; envelope's source-event list and replacement range — and leaves every other
;;;; number alone, because a captured generation's watermark, a workflow's own
;;;; sequence, a stream block index, and a numeric tool argument are not Session
;;;; sequence numbers.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A sequence is a reference only where the format says so
;;;;     `sessionFormatCount' is the seam's admission, and a mapping is an EQL
;;;;     hash-free vector indexed by source position rather than a JavaScript
;;;;     array; a source position at or beyond the vector is refused the same
;;;;     way `mapping[source] === undefined' is.
;;;;   `{...source}' is a COPY-LIST
;;;;     A replacement range keeps every member the released operation carried
;;;;     and rewrites only its two endpoints, so the operation is copied and its
;;;;     endpoints SETF rather than rebuilt from a fixed member list.

(in-package #:eikonal.harness.session.session-format-v2-to-v3)

(defun remap-event (event seq mapping)
  "Rewrite EVENT's own sequence number and every reference it carries.

SEQ is the event's target position and MAPPING the vector of earlier source
positions mapped to their target positions."
  (labels ((one (value)
             (let* ((source (session-format-count value "source event reference"))
                    (target (and (< source (length mapping)) (aref mapping source))))
               ;; The bound is the event's own source position, not the target
               ;; position it is being written to: a reference is earlier than
               ;; the event, which the caller may already have restated.
               (when (or (>= source (%field event :seq)) (null target))
                 (error 'session-format-error
                        :message "reference must name an earlier source event"))
               target))
           (list-ref (value)
             (unless (%array-p value)
               (error 'session-format-error
                      :message "sequence references must be an array"))
             (map 'vector #'one value))
           (range-ref (value)
             (let* ((source (%record value "sequence range"))
                    (copy (copy-list source)))
               (setf (getf copy :start) (one (%field source :start)))
               (setf (getf copy :end) (one (%field source :end)))
               copy)))
    (let* ((type (%field event :type))
           (data (%record (%field event :data) (%text type)))
           (mapped (case type
                     (:command/done
                      (if (not (%member-present-p data :source-event-seq))
                          data
                          (let ((copy (copy-list data)))
                            (setf (getf copy :source-event-seq)
                                  (one (%field data :source-event-seq)))
                            copy)))
                     ((:compaction/summary :compaction/prune)
                      (let ((copy (copy-list data)))
                        (setf (getf copy :shadowed-range)
                              (range-ref (%field data :shadowed-range)))
                        (setf (getf copy :shadowed-seqs)
                              (list-ref (%field data :shadowed-seqs)))
                        copy))
                     ((:session/title :session/title-llm-request)
                      (let ((copy (copy-list data)))
                        (setf (getf copy :message-seqs)
                              (list-ref (%field data :message-seqs)))
                        copy))
                     (t data))))
      (let ((copy (copy-list event)))
        (setf (getf copy :seq) seq)
        (setf (getf copy :data) mapped)
        (when (%member-present-p event :source-event-seqs)
          (setf (getf copy :source-event-seqs)
                (list-ref (%field event :source-event-seqs))))
        (when (and (%member-present-p event :surface-op)
                   (not (eq (%field event :surface-op) :append)))
          (setf (getf copy :surface-op) (range-ref (%field event :surface-op))))
        copy))))
