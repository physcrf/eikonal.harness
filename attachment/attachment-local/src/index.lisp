;;;; index.lisp --- the local content-addressed attachment backend
;;;;
;;;; Port of `packages/attachment/attachment-local/src/index.ts`.
;;;;
;;;; The provider resolves a versioned storage root and a cache root below the
;;;; harness home, publishes the deployment's image limits and normalization
;;;; policy, and serves the seam's members from the store and file-store modules.
;;;; The file half is complete; the image half judges everything it can without a
;;;; raster decoder — the byte limit, the batch limits the seam already applies,
;;;; the pass-through judgement, and the request-image identity — and refuses at
;;;; the decode.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   There is no native image library
;;;;     Upstream loads `sharp' lazily and works whenever the binding is present.
;;;;     This port introduces no external binary, so decoding, normalization, and
;;;;     request-image derivation refuse through NATIVE-IMAGE-UNSUPPORTED-ERROR;
;;;;     see ERRORS.LISP and §4.3 of the ledger.  The provider still mounts, still
;;;;     stores and serves verbatim files, and still validates everything that
;;;;     does not need a decoder, which is what keeps the `attachments' service
;;;;     present for the tools whose registration depends on it.
;;;;   There is no shared-request registry
;;;;     Upstream coalesces concurrent derivations of one variant id and cancels
;;;;     the shared work when the last waiter leaves.  A synchronous port cannot
;;;;     have two derivations of one key in flight, so there is nothing to
;;;;     coalesce and nothing to cancel; the same reading the sibling providers
;;;;     record for their operation chains.
;;;;   The compression bound has no queue
;;;;     See LADDER.LISP: the concurrency is resolved and validated, and the slot
;;;;     it bounds is never occupied for longer than one call.
;;;;   The configuration is validated by a schema and re-checked where it matters
;;;;     `LocalAttachmentStore.Config' defaults every limit and validates the
;;;;     concurrency's integral range in the constructor.  The schema here does the
;;;;     same, and the constructor re-checks the range so a programmatic
;;;;     construction that bypassed the schema cannot install an unusable bound —
;;;;     the same two-step the original performs.

(in-package #:eikonal.harness.attachment.attachment-local)

;;; ---------------------------------------------------------------------------
;;; Deployment defaults
;;; ---------------------------------------------------------------------------

(defparameter +default-max-image-bytes+ (* 20 1024 1024)
  "Maximum encoded bytes accepted for one submitted image; larger sources are
refused rather than shrunk.")

(alexandria:define-constant +default-max-images-per-message+ 20
  :test #'equalp
  :documentation "Maximum images accepted in one submitted message.")

(defparameter +default-max-message-image-bytes+ (* 200 1024 1024)
  "Maximum aggregate encoded image bytes accepted in one submitted message.")

(alexandria:define-constant +default-max-image-pixels+ 64000000
  :test #'equalp
  :documentation "Maximum intrinsic pixels accepted for one submitted image.")

(alexandria:define-constant +default-max-image-dimension+ 8192
  :test #'equalp
  :documentation "Maximum intrinsic width and height accepted for one submitted image.")

(defparameter +default-normalized-image-max-pixels+ (* 2048 2048)
  "Total-pixel budget of the stored normalized image.

A larger source is admitted and downscaled proportionally, so admission bounds
what rides every later model request without refusing ordinary large sources.")

(alexandria:define-constant +default-normalized-image-max-dimension+ 8192
  :test #'equalp
  :documentation "Long-edge cap of the stored normalized image, applied after the pixel budget.")

(defparameter +default-normalized-image-max-bytes+ (* 4 1024 1024)
  "Encoded-byte target of the stored normalized image.")

(alexandria:define-constant +default-image-compression-concurrency+ 2
  :test #'equalp
  :documentation "Conservative default number of simultaneous native transformations per store.")

(alexandria:define-constant +max-image-compression-concurrency+ 8
  :test #'equalp
  :documentation "Maximum configurable native transformations per store.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defun %limit-schema (default)
  "A positive-integer limit schema whose omission takes DEFAULT."
  (schemastery:schema-default
   (schemastery:schema-min (schemastery:schema-natural) 1)
   default))

(defparameter +config-schema+
  (schemastery:schema-object
   (list :dsh-home (schemastery:schema-string)
         :max-image-bytes (%limit-schema +default-max-image-bytes+)
         :max-images-per-message (%limit-schema +default-max-images-per-message+)
         :max-message-image-bytes (%limit-schema +default-max-message-image-bytes+)
         :max-image-pixels (%limit-schema +default-max-image-pixels+)
         :max-image-dimension (%limit-schema +default-max-image-dimension+)
         :normalized-image-max-pixels (%limit-schema +default-normalized-image-max-pixels+)
         :normalized-image-max-dimension (%limit-schema +default-normalized-image-max-dimension+)
         :normalized-image-max-bytes (%limit-schema +default-normalized-image-max-bytes+)
         :image-compression-concurrency
         (schemastery:schema-default
          (schemastery:schema-max
           (schemastery:schema-min (schemastery:schema-natural) 1)
           +max-image-compression-concurrency+)
          +default-image-compression-concurrency+)))
  "The plugin's configuration shape.

Every limit is defaulted here, never inline at a use site, which is what the
original's Schemastery `Config' does.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(cordis:defservice local-attachment-store (attachment-store)
    ((root :initform nil :accessor local-attachment-root)
     (cache-root :initform nil :accessor local-attachment-cache-root)
     (image-limits :initform nil :accessor local-attachment-image-limits)
     (normalization-policy :initform nil :accessor local-attachment-normalization-policy)
     (image-compression-concurrency :initform +default-image-compression-concurrency+
                                    :accessor local-attachment-image-compression-concurrency)
     (compression :initform nil :accessor local-attachment-compression))
  :config #'validate-config
  :documentation
  "Local content-addressed attachment backend, registered as the `attachments' service.

ROOT is the absolute versioned storage tree (`<home>/attachments/v1') and
CACHE-ROOT the request-image cache below the harness cache directory.  IMAGE-LIMITS
is the deployment-resolved admission policy and NORMALIZATION-POLICY the resolved
normalized-image policy; both are frozen values a consumer reads, never defaults
recomputed at a call site.")

(defmethod initialize-instance :before ((store local-attachment-store)
                                        &key config &allow-other-keys)
  "Resolve the roots, limits, and policies before the base class registers anything.

A :BEFORE method runs before the slots are bound from the initargs, so the
configuration is read from the keyword arguments; the slots it sets are not
overwritten afterwards, because SHARED-INITIALIZE leaves a bound slot alone."
  (let* ((home (resolve-dsh-home (getf config :dsh-home)))
         (concurrency (or (getf config :image-compression-concurrency)
                          +default-image-compression-concurrency+)))
    (unless (and (integerp concurrency)
                 (<= 1 concurrency +max-image-compression-concurrency+))
      (error 'configuration-error
             :detail (format nil "attachment-local: imageCompressionConcurrency must be an integer from 1 through ~d"
                             +max-image-compression-concurrency+)))
    (setf (local-attachment-root store) (join-path home "attachments" "v1")
          (local-attachment-cache-root store)
          (eikonal.harness.cache-path (list :dsh-home (getf config :dsh-home)) "attachments")
          (local-attachment-image-limits store)
          (list :max-image-bytes (or (getf config :max-image-bytes) +default-max-image-bytes+)
                :max-images-per-message (or (getf config :max-images-per-message)
                                            +default-max-images-per-message+)
                :max-message-image-bytes (or (getf config :max-message-image-bytes)
                                             +default-max-message-image-bytes+)
                :max-image-pixels (or (getf config :max-image-pixels) +default-max-image-pixels+)
                :max-image-dimension (or (getf config :max-image-dimension)
                                         +default-max-image-dimension+)
                ;; The four verified media types; the deployment accepts all of
                ;; them, and a consumer reads the set from the limits.
                :media-types (coerce +image-media-types+ 'vector))
          (local-attachment-normalization-policy store)
          (make-normalization-policy
           (or (getf config :normalized-image-max-pixels) +default-normalized-image-max-pixels+)
           (or (getf config :normalized-image-max-dimension)
               +default-normalized-image-max-dimension+)
           (or (getf config :normalized-image-max-bytes) +default-normalized-image-max-bytes+))
          (local-attachment-image-compression-concurrency store) concurrency
          (local-attachment-compression store) (make-compression-limiter concurrency))))

;;; ---------------------------------------------------------------------------
;;; The image half
;;; ---------------------------------------------------------------------------

(defmethod attachment-store-image-limits ((store local-attachment-store))
  "The deployment-resolved image admission policy."
  (local-attachment-image-limits store))

(defmethod attachment-store-validate-image ((store local-attachment-store) input)
  "Validate one image without persisting it."
  (compression-limiter-run
   (local-attachment-compression store)
   (lambda ()
     (validate-image-file input
                          (local-attachment-image-limits store)
                          (local-attachment-normalization-policy store)))))

(defmethod attachment-store-save-images ((store local-attachment-store) inputs)
  "Validate every member, then commit each in order."
  (attachment-store-validate-image-batch store inputs)
  (let ((prepared (map 'vector
                       (lambda (input)
                         (compression-limiter-run
                          (local-attachment-compression store)
                          (lambda ()
                            (prepare-image-file input
                                                (local-attachment-image-limits store)
                                                (local-attachment-normalization-policy store)))))
                       inputs)))
    (map 'vector
         (lambda (image)
           (commit-prepared-image-file (local-attachment-root store) image))
         prepared)))

(defmethod attachment-store-save-image ((store local-attachment-store) input)
  "Prepare and publish one image."
  (let ((prepared (compression-limiter-run
                   (local-attachment-compression store)
                   (lambda ()
                     (prepare-image-file input
                                         (local-attachment-image-limits store)
                                         (local-attachment-normalization-policy store))))))
    (commit-prepared-image-file (local-attachment-root store) prepared)))

(defmethod attachment-store-read-image ((store local-attachment-store) ref &optional signal)
  "Read and verify one stored image."
  (read-image-file (local-attachment-root store) ref signal))

(defmethod attachment-store-image-host-path ((store local-attachment-store) ref)
  "The normalized object's absolute host path."
  (normalized-image-path (local-attachment-root store) ref))

;;; ---------------------------------------------------------------------------
;;; The file half
;;; ---------------------------------------------------------------------------

(defmethod attachment-store-save-file ((store local-attachment-store) input)
  "Commit one file byte for byte."
  (save-file-verbatim (local-attachment-root store) input))

(defmethod attachment-store-save-file-stream ((store local-attachment-store) input)
  "Commit one file byte for byte from ordered chunks."
  (save-file-stream-verbatim (local-attachment-root store) input))

(defmethod attachment-store-read-file-stream ((store local-attachment-store)
                                              ref &optional signal)
  "Answer the reader over one stored file's exact bytes."
  (read-file-stream-verbatim (local-attachment-root store) ref signal))

(defmethod attachment-store-file-host-path ((store local-attachment-store) ref)
  "The verbatim file object's absolute host path."
  (stored-file-path (local-attachment-root store) ref))

;;; ---------------------------------------------------------------------------
;;; Request images
;;; ---------------------------------------------------------------------------

(defmethod attachment-store-read-image-request ((store local-attachment-store)
                                                ref target &optional signal)
  "Read the stored image, then derive or reuse one model-request version.

The stored object is read and verified first, so a missing or corrupt object is
refused on its own terms before the derivation is attempted."
  (let ((stored (read-image-file (local-attachment-root store) ref signal)))
    (read-request-image-file (local-attachment-cache-root store) stored target signal)))
