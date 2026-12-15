;;;; errors.lisp --- the refusals this backend authors itself
;;;;
;;;; Port of the two failure sites the original does not route through
;;;; `AttachmentError': a missing raster encoder, which upstream reaches through
;;;; `requireSharp()' and reports as whatever the module loader throws, and a
;;;; rejected configuration, which the constructor throws as a plain `Error'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The missing-encoder refusal is a class, and keeps a routable code
;;;;     Upstream never names the missing binding: `requireSharp()' rejects with
;;;;     the loader's own error, and each caller maps that to whatever code its
;;;;     own catch produces (`INVALID_IMAGE' while decoding, `ATTACHMENT_WRITE_
;;;;     FAILED' while normalizing).  One class here names the fact the port
;;;;     introduces — no external raster encoder is installed — and carries the
;;;;     `:attachment-write-failed' code, because a deployment missing an encoder
;;;;     binary is a server-side fault rather than a caller-correctable one.  It
;;;;     subclasses the seam's ATTACHMENT-ERROR, so a consumer that routes on the
;;;;     class or checks IS-ATTACHMENT-ERROR still recognizes it.
;;;;
;;;;   A rejected configuration is a class rather than a plain Error
;;;;     `new Error("attachment-local: imageCompressionConcurrency must be …")'
;;;;     carries no type; the class is new information, and the sentence is
;;;;     reproduced exactly.
;;;;
;;;;   An abort check signals the signal's own reason
;;;;     The original's `signal.throwIfAborted()' throws the reason.  A reason
;;;;     that is a condition is re-signalled as it stands, so its identity
;;;;     survives; any other reason becomes an error carrying its text.  This is
;;;;     the same reading EIKONAL.HARNESS.ATTACHMENT.ATTACHMENT's own default members take.

(in-package #:eikonal.harness.native.attachment-local)

;;; ---------------------------------------------------------------------------
;;; The external raster encoder
;;; ---------------------------------------------------------------------------

(define-condition native-image-unsupported-error (attachment-error)
  ()
  (:default-initargs :code :attachment-write-failed)
  (:documentation
   "A raster operation was asked for on a machine with no external image encoder.

The code is `:attachment-write-failed' — the original's catch-all for a raster
operation that could not complete — and the message names the operation, so a
surface can say which capability is missing without quoting bytes or paths."))

(defun %native-image-unsupported (operation)
  "Signal NATIVE-IMAGE-UNSUPPORTED-ERROR naming OPERATION."
  (error 'native-image-unsupported-error
         :message (format nil "No external image encoder (ImageMagick) is installed, so ~a is unavailable."
                          operation)))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(define-condition configuration-error (error)
  ((detail :initarg :detail :reader configuration-error-detail))
  (:documentation
   "The service configuration was rejected before it could be resolved.

The original's constructor threw this for an unusable concurrency bound; here
ACTIVATE's RESOLVE-CONFIGURATION performs the same check, before the provider can
serve one call.

DETAIL is the sentence the original threw.")
  (:report (lambda (condition stream)
             (write-string (configuration-error-detail condition) stream))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(defun throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has already aborted, and answer NIL otherwise.

The original's `signal.throwIfAborted()' throws the abort reason; a reason that is
a condition is re-signalled as it stands, so its identity survives, and any other
reason becomes an error carrying its text."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error 'simple-error
                 :format-control "~a"
                 :format-arguments (list (or reason "the request was cancelled")))))))
