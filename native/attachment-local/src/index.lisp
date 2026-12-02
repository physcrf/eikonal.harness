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
;;;; Differences from the original:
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
;;;;   The configuration is validated and resolved by the service, in ACTIVATE
;;;;     `LocalAttachmentStore.Config' defaults every limit and validates the
;;;;     concurrency's integral range in the constructor, and the original's
;;;;     plugin channel ran the schema before that.  Here the schema and the range
;;;;     check both run in ACTIVATE, before the provider can serve one call, so a
;;;;     programmatic construction that skipped the mount cannot install an
;;;;     unusable bound either.  RESOLVE-CONFIGURATION keeps the constructor's
;;;;     sentence verbatim.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice local-attachment-store (attachment-store)' with a
;;;;     `CONFIG' validator becomes LOCAL-ATTACHMENT-STORE, a plain
;;;;     EIKONAL.HARNESS.NATIVE.SERVICE service.  The row's configuration is the
;;;;     constructor argument; the resolved roots, limits, and policy are slots
;;;;     ACTIVATE fills.  This provider registers nothing on a host — its object
;;;;     tree is the whole of its state — so ACTIVATE keeps the empty disposer
;;;;     list the native lifetime stores and DEACTIVATE withdraws it in reverse.
;;;;   The protocol methods are specialized on this class
;;;;     The legacy provider was an ATTACHMENT-STORE subclass, so it inherited
;;;;     the seam's protocol methods.  The native class is a plain service that
;;;;     does not inherit the seam's abstract class (the adapter's `:provide'
;;;;     would activate it twice), so the methods at the end of this file
;;;;     specialize the native seam's generic functions on it directly: a
;;;;     consumer that calls them with the object the tree provides under
;;;;     EIKONAL.HARNESS.NATIVE.ATTACHMENT:+ATTACHMENTS-SERVICE-NAME+ sees no
;;;;     difference, and no consumer changes an import.

(in-package #:eikonal.harness.native.attachment-local)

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
  "The service's configuration shape.

Every limit is defaulted here, never inline at a use site, which is what the
original's Schemastery `Config' does.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for the service's configuration slot."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION and answer the deployment plist ACTIVATE installs.

The concurrency range is judged first, on the raw value, so an unusable bound is
refused with CONFIGURATION-ERROR carrying the original constructor's sentence —
the refusal a programmatic configuration sees, whether or not it passed through
the schema.  The schema then supplies every omitted limit, and the answer carries
the resolved roots, the frozen image limits, the normalization policy, and the
compression limiter.

The configuration is read from the plist rather than from a context: the row's
own settings are constructor data in the native composition."
  (let ((concurrency (or (getf configuration :image-compression-concurrency)
                         +default-image-compression-concurrency+)))
    (unless (and (integerp concurrency)
                 (<= 1 concurrency +max-image-compression-concurrency+))
      (error 'configuration-error
             :detail (format nil "attachment-local: imageCompressionConcurrency must be an integer from 1 through ~d"
                             +max-image-compression-concurrency+)))
    (multiple-value-bind (resolved issues) (validate-config configuration)
      (when issues
        (error 'cordis:validation-error :issues issues))
      (let ((home (resolve-dsh-home (getf resolved :dsh-home))))
        (list :root (join-path home "attachments" "v1")
              :cache-root (eikonal.harness.cache-path
                           (list :dsh-home (getf resolved :dsh-home)) "attachments")
              :image-limits
              (list :max-image-bytes (or (getf resolved :max-image-bytes)
                                         +default-max-image-bytes+)
                    :max-images-per-message (or (getf resolved :max-images-per-message)
                                                +default-max-images-per-message+)
                    :max-message-image-bytes (or (getf resolved :max-message-image-bytes)
                                                 +default-max-message-image-bytes+)
                    :max-image-pixels (or (getf resolved :max-image-pixels)
                                          +default-max-image-pixels+)
                    :max-image-dimension (or (getf resolved :max-image-dimension)
                                             +default-max-image-dimension+)
                    ;; The four verified media types; the deployment accepts all
                    ;; of them, and a consumer reads the set from the limits.
                    :media-types (coerce +image-media-types+ 'vector))
              :normalization-policy
              (make-normalization-policy
               (or (getf resolved :normalized-image-max-pixels)
                   +default-normalized-image-max-pixels+)
               (or (getf resolved :normalized-image-max-dimension)
                   +default-normalized-image-max-dimension+)
               (or (getf resolved :normalized-image-max-bytes)
                   +default-normalized-image-max-bytes+))
              :concurrency concurrency
              :compression (make-compression-limiter concurrency))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service local-attachment-store
    (:documentation
     "Local content-addressed attachment backend.

CONFIGURATION is the row's own configuration plist.  ACTIVATE validates and
resolves it into ROOT, the absolute versioned storage tree
(`<home>/attachments/v1'); CACHE-ROOT, the request-image cache below the harness
cache directory; IMAGE-LIMITS, the deployment-resolved admission policy;
NORMALIZATION-POLICY, the resolved normalized-image policy; and the compression
limiter.  Both policies are frozen values a consumer reads, never defaults
recomputed at a call site.  The provider registers nothing on a host, so
DISPOSERS stays empty; the slot is still the native lifetime's record of what
ACTIVATE started, and DEACTIVATE withdraws it in reverse.")
  ((configuration :initarg :configuration :initform nil
                  :reader local-attachment-configuration)
   (root :initform nil :accessor local-attachment-root)
   (cache-root :initform nil :accessor local-attachment-cache-root)
   (image-limits :initform nil :accessor local-attachment-image-limits)
   (normalization-policy :initform nil :accessor local-attachment-normalization-policy)
   (image-compression-concurrency :initform +default-image-compression-concurrency+
                                  :accessor local-attachment-image-compression-concurrency)
   (compression :initform nil :accessor local-attachment-compression)
   (disposers :initform '() :accessor local-attachment-disposers)))

(defmethod activate ((store local-attachment-store))
  "Resolve the deployment configuration into the provider's slots.

The configuration is resolved before a single call can be served, so a refused
field leaves the provider with no roots and no limits rather than with defaults a
caller never asked for.  This provider registers nothing, so every disposer it
keeps is the empty list; the slot is still set here, which is what the native
lifetime records."
  (let ((resolved (resolve-configuration (local-attachment-configuration store))))
    (setf (local-attachment-root store) (getf resolved :root)
          (local-attachment-cache-root store) (getf resolved :cache-root)
          (local-attachment-image-limits store) (getf resolved :image-limits)
          (local-attachment-normalization-policy store) (getf resolved :normalization-policy)
          (local-attachment-image-compression-concurrency store) (getf resolved :concurrency)
          (local-attachment-compression store) (getf resolved :compression)
          (local-attachment-disposers store) '()))
  store)

(defmethod deactivate ((store local-attachment-store))
  "Withdraw everything ACTIVATE started, in reverse order.

An immutable-object tree has no listener, registration, or open handle to
withdraw, so the list is normally empty; running it in reverse is still the
contract, and it keeps a future registration honest."
  (dolist (dispose (reverse (local-attachment-disposers store)))
    (funcall dispose))
  (setf (local-attachment-disposers store) '())
  (values))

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

(defun %batch-error (message code)
  "Signal an ATTACHMENT-ERROR carrying MESSAGE and CODE."
  (error 'attachment-error :message message :code code))

(defmethod attachment-store-validate-image-batch ((store local-attachment-store) inputs)
  "Validate one ordered image batch before committing any member.

The seam's base class carries this gate and a subclass inherited it; this class is
not that subclass, so the gate is restated here in the base member's own words.
Count, aggregate-byte, and deployment media-type limits are enforced before any
member reaches VALIDATE-IMAGE, so a refused batch starts no validation and no
write."
  (let* ((limits (attachment-store-image-limits store))
         (max-images (image-attachment-limits-max-images-per-message limits))
         (max-bytes (image-attachment-limits-max-message-image-bytes limits))
         (media-types (image-attachment-limits-media-types limits)))
    (when (> (length inputs) max-images)
      (%batch-error "Image batch exceeds the configured image-count limit."
                    :too-many-images))
    (let ((total-bytes (loop for input across inputs
                             sum (length (save-image-attachment-data input)))))
      (when (> total-bytes max-bytes)
        (%batch-error
         "Image batch exceeds the configured aggregate image-byte limit."
         :images-too-large)))
    (loop for input across inputs
          for media-type = (save-image-attachment-media-type input)
          unless (find media-type media-types :test #'string=)
            do (%batch-error
                (format nil "Image type ~a is not accepted by this deployment."
                        media-type)
                :unsupported-image-type))))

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

;;; ---------------------------------------------------------------------------
;;; Wire-form admission
;;; ---------------------------------------------------------------------------
;;; The seam's base class carries these two members, which delegate to the
;;; exported wire-form entry points; this class is not that subclass, so each is
;;; restated here over the same entry points.

(defmethod attachment-store-admit-encoded-file ((store local-attachment-store) input)
  "Decode and durably commit one canonical base64 file upload."
  (admit-encoded-file store input))

(defun %pass-through-admission-part (part)
  "Admit one non-image PART unchanged, as a fresh admitted part.

A `:text' part keeps its text and a `:file' part keeps its durable reference; the
original rebuilds each one rather than passing the input object through."
  (if (eq (attachment-admission-part-type part) :text)
      (list :type :text :text (attachment-admission-part-text part))
      (list :type :file :attachment (attachment-admission-part-attachment part))))

(defmethod attachment-store-admit-prompt-content ((store local-attachment-store) content)
  "Admit one Host prompt, replacing each uploaded image with its durable reference.

Text and durable file references pass through unchanged, and a prompt without
image parts performs no storage operation."
  (if (every (lambda (part)
               (not (eq (attachment-admission-part-type part) :image)))
             content)
      ;; No image part: nothing reaches image storage, and every part passes
      ;; through as a fresh admitted part.
      (map 'vector #'%pass-through-admission-part content)
      (let ((refs (admit-encoded-images
                   store
                   (remove-if-not (lambda (part)
                                    (eq (attachment-admission-part-type part) :image))
                                  content)))
            (next 0))
        (map 'vector
             (lambda (part)
               (case (attachment-admission-part-type part)
                 (:text (list :type :text
                              :text (attachment-admission-part-text part)))
                 (:file (list :type :file
                              :attachment
                              (attachment-admission-part-attachment part)))
                 (t (prog1 (list :type :image :attachment (aref refs next))
                      (incf next)))))
             content))))

(defmethod attachment-store-is-attachment-error ((store local-attachment-store) error)
  "Whether ERROR is a failure emitted by this attachment capability."
  (declare (ignore store))
  (is-attachment-error error))
