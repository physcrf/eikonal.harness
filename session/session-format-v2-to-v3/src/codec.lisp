;;;; codec.lisp --- the released-v3 physical codec
;;;;
;;;; Port of packages/session/session-format-v2-to-v3/src/codec.ts.
;;;;
;;;; The physical codec for the third released generation.  Its framing is the
;;;; second generation's with one difference: the header states version 3, and
;;;; the body is validated twice — structurally before recovery, so a structural
;;;; violation cannot be swallowed by a recoverable tail, and semantically after
;;;; source-event range decoding, so an event that only becomes inspectable once
;;;; its ranges are flattened is still checked.  A semantic violation under
;;;; `recoverable' is retained as the first issue and every later event is
;;;; dropped; a `turn/end' after an issue is re-signalled at once, as in the
;;;; second generation, because a turn boundary is what makes the remainder
;;;; interpretable.  The inherited cut is re-derived from the events this codec
;;;; itself accepted, which is why a discarded inherited marker does not become
;;;; the cut.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The codec and its encoder are two structures
;;;;     Upstream `releasedV3SessionFormatCodec' implements both
;;;;     `SessionFormatCodec' and `SessionFormatCurrentEncoder'.  This port's
;;;;     seam spells those with two structures, so the reader is
;;;;     `RELEASED-V3-SESSION-FORMAT-CODEC' and the writer is
;;;;     `RELEASED-V3-SESSION-FORMAT-ENCODER'.
;;;;   The two constants follow their builders
;;;;     A DEFPARAMETER evaluates its form when the file loads, so the codec and
;;;;     the encoder are defined before the constants that hold them.
;;;;   The sink is one structure reused across rows
;;;;     Upstream builds a fresh object per `decodeRow' call, closing over the
;;;;     decoder's own `issue' and `acceptedInheritedCut'.  A structure whose
;;;;     CONTEXT slot is reset for each row shares those two by construction,
;;;;     which is what keeps the recovery policy the decoder's rather than a
;;;;     row's.
;;;;   `Object.hasOwn' is a plist walk and `Array.isArray' is %ARRAY-P
;;;;     See `helpers.lisp'.
;;;;   An accepted inherited cut is a flag plus a number
;;;;     `acceptedInheritedCut' may be zero, so absence is `NIL' and a stated
;;;;     zero is carried by the flag beside it.

(in-package #:eikonal.harness.session.session-format-v2-to-v3)

;;; ---------------------------------------------------------------------------
;;; The structural wrapper
;;; ---------------------------------------------------------------------------

(defun assert-v3-row-admission (row)
  "Validate the V3 admission rules of one raw physical or logical row."
  (assert-v3-structural-row row)
  (when (is-session-format-json-object row)
    (assert-v3-event-admission row))
  nil)

;;; ---------------------------------------------------------------------------
;;; The header
;;; ---------------------------------------------------------------------------

(defun %v2-physical-header (value)
  "Read VALUE as a v3 physical header and answer it restated as v2.

The third generation's header is the second's with a different version, so the
released-v2 codec can decode it once the version is rewritten."
  (let ((header (snapshot-session-format-json value "format v3 physical header")))
    (unless (and (is-session-format-json-object header)
                 (eql (%field header :version) 3))
      (error 'session-format-error
             :message "expected format v3 physical Session header"))
    (let ((copy (copy-list header)))
      (setf (getf copy :version) 2)
      copy)))

(defun decode-v3-physical-header (value)
  "Decode one v3 physical header into its logical metadata."
  (let ((logical (funcall (session-format-codec-decode-header released-v2-session-format-codec)
                          (%v2-physical-header value))))
    (let ((copy (copy-list logical)))
      (setf (getf copy :version) 3)
      copy)))

;;; ---------------------------------------------------------------------------
;;; The row sink
;;; ---------------------------------------------------------------------------

(defstruct (v3-decoder-sink (:constructor %make-v3-decoder-sink ()))
  "The downstream context one released-v3 decoder emits into.

CONTEXT is the sink the caller handed the current row.  ISSUE is the first
retained semantic failure, or NIL.  ACCEPTED-INHERITED-CUT is the cut a retained
inherited end-seed marker named, with ACCEPTED-INHERITED-CUT-P telling an absent
cut from a cut of zero."
  context
  recovery
  issue
  accepted-inherited-cut
  (accepted-inherited-cut-p nil))

(defmethod emit-event ((sink v3-decoder-sink) event)
  "Admit, validate, and forward one decoded released-v3 event."
  (assert-v3-event-admission event)
  (when (null (v3-decoder-sink-issue sink))
    (handler-case (assert-v3-event event)
      (error (condition)
        (if (eq (v3-decoder-sink-recovery sink) :strict)
            (error condition)
            (setf (v3-decoder-sink-issue sink) condition)))))
  (when (v3-decoder-sink-issue sink)
    (when (eq (%field event :type) :turn/end)
      (error (v3-decoder-sink-issue sink)))
    (return-from emit-event nil))
  (when (and (eq (%field event :type) :session/end-seed)
             (is-session-format-json-object (%field event :data))
             (eq (%field (%field event :data) :inherited) t))
    (setf (v3-decoder-sink-accepted-inherited-cut sink) (%field event :seq))
    (setf (v3-decoder-sink-accepted-inherited-cut-p sink) t))
  (emit-event (v3-decoder-sink-context sink) event))

(defmethod emit-run ((sink v3-decoder-sink) run)
  "Forward one compact run to the caller's context unexpanded."
  (emit-run (v3-decoder-sink-context sink) run))

;;; ---------------------------------------------------------------------------
;;; Building the decoder
;;; ---------------------------------------------------------------------------

(defun create-v3-decoder (value recovery)
  "Build the stateful row decoder for one released-v3 restore."
  (let* ((decoder (funcall (session-format-codec-create-decoder released-v2-session-format-codec)
                           (%v2-physical-header value) recovery))
         (sink (%make-v3-decoder-sink)))
    (setf (v3-decoder-sink-recovery sink) recovery)
    (make-session-format-artifact-decoder
     :header (let ((header (copy-list (session-format-artifact-decoder-header decoder))))
               (setf (getf header :version) 3)
               header)
     :header-inherited-event-count nil
     :decode-row (lambda (row context)
                   (assert-v3-row-admission row)
                   (setf (v3-decoder-sink-context sink) context)
                   (funcall (session-format-artifact-decoder-decode-row decoder) row sink))
     :finish (lambda (context)
               (if (null (v3-decoder-sink-issue sink))
                   (funcall (session-format-artifact-decoder-finish decoder) context)
                   (let* ((header (session-format-artifact-decoder-header decoder))
                          (seeded (eq (%field header :is-seeded) t))
                          (accepted (v3-decoder-sink-accepted-inherited-cut-p sink)))
                     (when (and seeded (not accepted))
                       (error 'session-format-error
                              :message "format v3 seeded Session lacks an accepted inherited end-seed marker"))
                     (when (and (not seeded) accepted)
                       (error 'session-format-error
                              :message "format v3 unseeded Session contains an inherited end-seed marker"))
                     (or (v3-decoder-sink-accepted-inherited-cut sink) 0)))))))

;;; ---------------------------------------------------------------------------
;;; The encoder
;;; ---------------------------------------------------------------------------

(defun encode-v3-header (header inherited-event-count)
  "Encode one released-v3 logical header as its physical record."
  (assert-released-v3-header header)
  (let* ((v2 (copy-list header))
         (encoded nil))
    (setf (getf v2 :version) 2)
    (setf encoded (funcall (session-format-current-encoder-encode-header
                            released-v2-session-format-encoder)
                           v2 inherited-event-count))
    (let ((copy (copy-list encoded)))
      (setf (getf copy :version) 3)
      copy)))

(defun encode-v3-event (event)
  "Encode one released-v3 logical event as its physical record."
  (assert-v3-event-admission event)
  (assert-v3-event event)
  (funcall (session-format-current-encoder-encode-event released-v2-session-format-encoder)
           event))

;;; ---------------------------------------------------------------------------
;;; The frozen codec and encoder
;;; ---------------------------------------------------------------------------

(defparameter released-v3-session-format-codec
  (make-session-format-codec
   :version 3
   :decode-header #'decode-v3-physical-header
   :create-decoder #'create-v3-decoder)
  "Frozen physical JSON codec for the released v3 layout.")

(defparameter released-v3-session-format-encoder
  (make-session-format-current-encoder
   :encode-header #'encode-v3-header
   :encode-event #'encode-v3-event)
  "Frozen physical record encoder for the released v3 layout.")
