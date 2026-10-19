;;;; references.lisp --- remap released V3 local event references
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/references.ts.
;;;;
;;;; The V3-to-V4 migration may insert an interrupted-turn result, which shifts
;;;; every later position.  A first-party event's references name source positions,
;;;; so they are remapped through the stage's source-to-target table; a reference
;;;; that does not name an earlier source event is refused rather than guessed.
;;;; Generation-qualified captures and numeric payloads stay untouched.
;;;;
;;;; Differences from the original:
;;;;   Members are kebab keywords and the mapping is a vector
;;;;     `sourceEventSeq' is :SOURCE-EVENT-SEQ, a surface range's `startSeq' is
;;;;     :START-SEQ, and the mapping is an adjustable vector the stage grows as it
;;;;     emits, so a source position the stage never emitted is simply absent.
;;;;   An unchanged position answers the event itself
;;;;     The original's early `return event' is the EQ answer here.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(defun %reference-container (value)
  "VALUE admitted as a reference container object."
  (unless (is-session-format-json-object value)
    (error 'session-format-error
           :message "V3 event reference container must be an object"))
  value)

(defun %reference (value event-seq mapping)
  "VALUE's source position remapped through MAPPING, refusing a forward reference."
  (let* ((source (session-format-count value "V3 source event reference"))
         (target (and (< source (length mapping)) (aref mapping source))))
    (when (or (>= source event-seq) (null target))
      (error 'session-format-error
             :message "V3 reference must name an earlier source event"))
    target))

(defun %references (value event-seq mapping)
  "VALUE's reference array remapped, refusing anything that is not an array."
  (unless (%array-p value)
    (error 'session-format-error
           :message "V3 event references must be an array"))
  (let ((mapped (make-array (length value))))
    (loop for index below (length value)
          do (setf (aref mapped index)
                   (%reference (aref value index) event-seq mapping)))
    mapped))

(defun %remap-range (range subject event-seq mapping)
  "RANGE's `:START' and `:END' remapped, naming SUBJECT in a refusal."
  (declare (ignore subject))
  (let ((source (%reference-container range)))
    (%with-field (%with-field source :start
                              (%reference (%field source :start) event-seq mapping))
                 :end
                 (%reference (%field source :end) event-seq mapping))))

(defun remap-v3-references (event seq mapping)
  "EVENT with its local references remapped to target positions.

SEQ is the event's target position and MAPPING the target position of every
earlier source event.  An event already at its target position is answered
unchanged."
  (if (eql seq (%field event :seq))
      event
      (let* ((type (%field event :type))
             (original (%field event :data))
             (data original))
        (case type
          (:command/done
           (let ((source (%reference-container data)))
             (when (%member-present-p source :source-event-seq)
               (setf data (%with-field
                           source :source-event-seq
                           (%reference (%field source :source-event-seq)
                                       (%field event :seq) mapping))))))
          ((:compaction/summary :compaction/prune)
           (let* ((source (%reference-container data))
                  (range (%remap-range (%field source :shadowed-range) type
                                       (%field event :seq) mapping)))
             (setf data (%with-field source :shadowed-range range))
             (setf data (%with-field data :shadowed-seqs
                                     (%references (%field source :shadowed-seqs)
                                                  (%field event :seq) mapping)))))
          ((:session/title :session/title-llm-request)
           (let ((source (%reference-container data)))
             (setf data (%with-field source :message-seqs
                                     (%references (%field source :message-seqs)
                                                  (%field event :seq) mapping)))))
          (:image/offload
           (let* ((source (%reference-container data))
                  (targets (%field source :targets)))
             (unless (%array-p targets)
               (error 'session-format-error
                      :message "V3 image offload targets must be an array"))
             (let ((mapped (make-array (length targets))))
               (loop for index below (length targets)
                     for target = (%reference-container (aref targets index))
                     do (setf (aref mapped index)
                              (%with-field
                               target :seq
                               (%reference (%field target :seq)
                                           (%field event :seq) mapping))))
               (setf data (%with-field source :targets mapped)))))
          (t nil))
        (unless (eq data original)
          (setf event (%with-field event :data data)))
        (let* ((surface (%field event :surface-op))
               (range (if (or (null surface) (eq surface :append))
                          nil
                          (%reference-container surface))))
          (when range
            (setf event
                  (%with-field
                   event :surface-op
                   (%with-field
                    (%with-field range :start-seq
                                 (%reference (%field range :start-seq)
                                             (%field event :seq) mapping))
                    :end-seq
                    (%reference (%field range :end-seq)
                                (%field event :seq) mapping))))))
        (when (%member-present-p event :source-event-seqs)
          (setf event (%with-field event :source-event-seqs
                                   (%references (%field event :source-event-seqs)
                                                (%field event :seq) mapping))))
        (%with-field event :seq seq))))
