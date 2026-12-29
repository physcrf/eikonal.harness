;;;; v5-codec.lisp --- native v5 framing over the released v4 codec
;;;;
;;;; The first native generation changes no physical framing: it keeps the v4
;;;; header and event rows and only owns the version number.  The codec therefore
;;;; delegates to the released v4 codec with the version rewritten to 4 and puts 5
;;;; back on the answer, exactly as v4 delegates to v2.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Not a port
;;;;     There is no upstream v5 codec; the native generation is defined by
;;;;     `docs/session-format.md'.  The reader takes the v4 admission rules
;;;;     because v5 intentionally adds none, and the writer keeps the v4 encoder.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(defun %physical-v4 (value)
  "VALUE admitted as a V5 physical header, answered with the released v4 version.

The framing is the last dsh generation's, so the delegated codec sees the version
it was frozen for."
  (unless (and (is-session-format-json-object value)
               (eql (%field value :version) 5))
    (error 'session-format-error
           :message "expected format v5 physical header"))
  (%with-field value :version 4))

;;; ---------------------------------------------------------------------------
;;; The frozen codec and encoder
;;; ---------------------------------------------------------------------------

(defparameter released-v5-session-format-codec
  (make-session-format-codec
   :version 5
   :decode-header
   (lambda (value)
     (%with-field
      (funcall (session-format-codec-decode-header
                released-v4-session-format-codec)
               (%physical-v4 value))
      :version 5))
   :create-decoder
   (lambda (value recovery)
     (let* ((inner (funcall (session-format-codec-create-decoder
                             released-v4-session-format-codec)
                            (%physical-v4 value) recovery)))
       (make-session-format-artifact-decoder
        :header (%with-field (session-format-artifact-decoder-header inner)
                             :version 5)
        :header-inherited-event-count
        (session-format-artifact-decoder-header-inherited-event-count inner)
        :decode-row (session-format-artifact-decoder-decode-row inner)
        :finish (session-format-artifact-decoder-finish inner)))))
  "The native V5 physical reader: the released v4 framing and admission.")

(defparameter released-v5-session-format-encoder
  (make-session-format-current-encoder
   :encode-header
   (lambda (header inherited-event-count)
     (assert-released-v5-header header)
     (%with-field
      (funcall (session-format-current-encoder-encode-header
                released-v4-session-format-encoder)
               (%with-field header :version 4)
               inherited-event-count)
      :version 5))
   :encode-event
   (lambda (event)
     (funcall (session-format-current-encoder-encode-event
               released-v4-session-format-encoder)
              event)))
  "The native V5 record writer over the released v4 encoder.")
