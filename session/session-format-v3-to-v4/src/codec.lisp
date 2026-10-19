;;;; codec.lisp --- V4 framing over the released physical codec
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/codec.ts.
;;;;
;;;; V4 keeps the released second generation's physical framing; only the header
;;;; version and the native admission passes differ.  The codec therefore delegates
;;;; to the released v2 codec with the version rewritten, and admits each row
;;;; through the V4 checks before the scanner can discard a recoverable suffix.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Codec and encoder are two structures
;;;;     Upstream one frozen object satisfies both `SessionFormatCodec' and
;;;;     `SessionFormatCurrentEncoder'; this port's seam splits them, so the reader
;;;;     is RELEASED-V4-SESSION-FORMAT-CODEC and the writer is
;;;;     RELEASED-V4-SESSION-FORMAT-ENCODER.
;;;;   The decoder is copied, not spread
;;;;     `{ ...decoder, header, decodeRow }' is a fresh artifact-decoder holding
;;;;     the delegated row reader and finisher, which is the same immutable value
;;;;     the original spreads.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(defun %physical-v2 (value)
  "VALUE admitted as a V4 physical header, answered with the released v2 version.

The body framing is the second generation's, so the delegated codec sees the
version it was frozen for."
  (unless (and (is-session-format-json-object value)
               (eql (%field value :version) 4))
    (error 'session-format-error
           :message "expected format v4 physical header"))
  (%with-field value :version 2))

(defun assert-v4-row-admission (row &optional known-event-types)
  "Apply native V4 admission to ROW before a scanner discards a recoverable suffix.

ROW may be a parsed physical row or a logical event.  An ignorable developer row is
deferred when KNOWN-EVENT-TYPES does not interpret developer messages, because
physical decoding cannot decide whether the payload is the reader's business; a
native reader passes its vocabulary and the developer check runs."
  (let ((defer-developer
          (and (is-session-format-json-object row)
               (eq (%field row :type) :developer/message)
               (eq (%field row :ignorable) t)
               (not (and known-event-types
                         (gethash :developer/message known-event-types))))))
    (unless defer-developer
      (assert-v4-developer-data row))
    (assert-v4-source-row-admission row)
    (assert-v4-retired-syntax row)
    (assert-v4-system-message-fields row)
    (when (and (is-session-format-json-object row)
               (eq (%field row :type) :tool/result))
      (assert-v4-tool-result-message row)
      (assert-v4-fork-result row))))

;;; ---------------------------------------------------------------------------
;;; The frozen codec
;;; ---------------------------------------------------------------------------

(defparameter released-v4-session-format-codec
  (make-session-format-codec
   :version 4
   :decode-header
   (lambda (value)
     (%with-field
      (funcall (session-format-codec-decode-header
                released-v2-session-format-codec)
               (%physical-v2 value))
      :version 4))
   :create-decoder
   (lambda (value recovery)
     (let* ((inner (funcall (session-format-codec-create-decoder
                             released-v2-session-format-codec)
                            (%physical-v2 value) recovery))
            (inner-decode (session-format-artifact-decoder-decode-row inner))
            (inner-finish (session-format-artifact-decoder-finish inner)))
       (make-session-format-artifact-decoder
        :header (%with-field (session-format-artifact-decoder-header inner)
                             :version 4)
        :header-inherited-event-count
        (session-format-artifact-decoder-header-inherited-event-count inner)
        :decode-row (lambda (row sink)
                      (assert-v4-row-admission row)
                      (funcall inner-decode row sink))
        :finish inner-finish))))
  "The released V4 physical reader: v2 framing with native V4 admission.")

(defparameter released-v4-session-format-encoder
  (make-session-format-current-encoder
   :encode-header
   (lambda (header inherited-event-count)
     (assert-released-v4-header header)
     (%with-field
      (funcall (session-format-current-encoder-encode-header
                released-v2-session-format-encoder)
               (%with-field header :version 2)
               inherited-event-count)
      :version 4))
   :encode-event
   (lambda (event)
     (when (and (eq (%field event :type) :developer/message)
                (eq (%field event :ignorable) t))
       (assert-v4-developer-data event)
       (assert-v4-retired-syntax event))
     (assert-v4-row-admission event)
     (funcall (session-format-current-encoder-encode-event
               released-v2-session-format-encoder)
              event)))
  "The released V4 record writer over the same framing.")
