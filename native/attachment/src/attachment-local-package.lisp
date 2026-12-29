;;;; package.lisp --- package definition
;;;;
;;;; The native port of EIKONAL.HARNESS.ATTACHMENT.ATTACHMENT-LOCAL.  The
;;;; attachment seam is imported rather than used, so every name this file needs
;;;; from it is visible in one place — the seam's protocol functions, its
;;;; vocabulary, and the wire-form admission entry points the two base-class
;;;; members delegate to.
;;;;
;;;; The seam's protocol functions are imported because this package supplies
;;;; methods for them: the native class is a plain service, so INDEX.LISP
;;;; specializes each one on it.  A consumer keeps calling
;;;; the seam's functions with the object the tree provides under
;;;; +ATTACHMENTS-SERVICE-NAME+ and sees no difference.
;;;;
;;;; The service protocol (DEFINE-SERVICE, ACTIVATE, DEACTIVATE) is USEd because
;;;; this module defines one service whose lifecycle functions are
;;;; specializations.  HOST stays qualified at the one site that needs its
;;;; validation condition.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: STORE.LISP publishes
;;;; immutable objects with `link', `fsync', and `chmod'.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.attachment-local
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.native.attachment
                ;; the service name, re-exported for a consumer that switches
                ;; its import to this package
                #:+attachments-service-name+
                ;; failures and their codes
                #:attachment-error
                #:attachment-error-code
                #:attachment-error-message
                #:is-attachment-error
                ;; the protocol this provider implements
                #:attachment-store-image-limits
                #:attachment-store-validate-image
                #:attachment-store-validate-image-batch
                #:attachment-store-save-images
                #:attachment-store-save-image
                #:attachment-store-read-image
                #:attachment-store-image-host-path
                #:attachment-store-admit-prompt-content
                #:attachment-store-admit-encoded-file
                #:attachment-store-is-attachment-error
                #:attachment-store-save-file
                #:attachment-store-save-file-stream
                #:attachment-store-read-file-stream
                #:attachment-store-file-host-path
                #:attachment-store-read-image-request
                ;; the wire-form admission the base members delegate to
                #:admit-encoded-images
                #:admit-encoded-file
                ;; the wire and durable shapes the provider reads
                #:attachment-admission-part-type
                #:attachment-admission-part-text
                #:attachment-admission-part-attachment
                #:request-image-dimensions
                #:image-attachment-ref-attachment-id
                #:image-attachment-ref-media-type
                #:image-attachment-ref-bytes
                #:image-attachment-ref-width
                #:image-attachment-ref-height
                #:image-attachment-ref-name
                #:file-attachment-ref-attachment-id
                #:file-attachment-ref-name
                #:file-attachment-ref-bytes
                #:save-file-attachment-data
                #:save-file-attachment-name
                #:save-file-stream-attachment-data
                #:save-file-stream-attachment-signal
                #:save-file-stream-attachment-name
                #:save-image-attachment-data
                #:save-image-attachment-media-type
                #:save-image-attachment-name
                #:image-attachment-limits-max-image-bytes
                #:image-attachment-limits-max-images-per-message
                #:image-attachment-limits-max-message-image-bytes
                #:image-attachment-limits-max-image-pixels
                #:image-attachment-limits-max-image-dimension
                #:image-attachment-limits-media-types
                #:image-request-target-width
                #:image-request-target-height
                #:image-request-target-max-bytes)
  (:import-from #:eikonal.harness.util.atomic-write
                #:ensure-directories)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:import-from #:eikonal.harness.util.home-paths
                #:resolve-dsh-home
                #:join-path
                #:eikonal.harness.cache-path)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export
   ;; the service name, re-exported under the seam's key
   #:+attachments-service-name+

   ;; deployment defaults, configurable through the service's schema
   #:+default-max-image-bytes+
   #:+default-max-images-per-message+
   #:+default-max-message-image-bytes+
   #:+default-max-image-pixels+
   #:+default-max-image-dimension+
   #:+default-normalized-image-max-pixels+
   #:+default-normalized-image-max-dimension+
   #:+default-normalized-image-max-bytes+
   #:+default-image-compression-concurrency+
   #:+max-image-compression-concurrency+
   #:attachment-local-config
   #:make-attachment-local-config
   #:attachment-local-config-dsh-home
   #:attachment-local-config-max-image-bytes
   #:attachment-local-config-max-images-per-message
   #:attachment-local-config-max-message-image-bytes
   #:attachment-local-config-max-image-pixels
   #:attachment-local-config-max-image-dimension
   #:attachment-local-config-normalized-image-max-pixels
   #:attachment-local-config-normalized-image-max-dimension
   #:attachment-local-config-normalized-image-max-bytes
   #:attachment-local-config-image-compression-concurrency
   #:resolve-configuration
   ;; failure
   #:native-image-unsupported-error
   #:configuration-error
   #:configuration-error-detail
   ;; digest
   #:sha256-octets
   #:sha256-hex
   #:make-sha256-state
   #:sha256-update
   #:sha256-final
   #:sha256-finish-hex
   #:octets-to-hex
   ;; the encoding ladder
   #:+image-encoding-qualities+
   #:+webp-encoding-effort+
   #:encode-first-within-limit
   #:is-exhausted-encoding
   #:exhausted-encoding
   #:make-exhausted-encoding
   #:exhausted-encoding-smallest
   #:compression-failure
   #:compression-limiter
   #:make-compression-limiter
   #:compression-limiter-run
   #:compression-limiter-concurrency
   ;; the bounded external raster encoder
   #:image-encoder-available-p
   #:image-encoder-executable
   #:*image-encoder-executable*
   #:image-encoding-ladder
   #:encode-image-with-ladder
   ;; raster facts
   #:+image-media-types+
   #:detected-image
   #:make-detected-image
   #:detected-image-media-type
   #:detected-image-width
   #:detected-image-height
   #:detected-image-animated
   #:detected-image-carries-metadata
   #:detected-image-depth
   #:detected-image-space
   #:detected-image-has-alpha
   #:encoded-alpha-is-compatible
   #:detect-image
   #:probe-image
   ;; normalization
   #:normalization-policy
   #:make-normalization-policy
   #:can-pass-through-normalization
   #:initial-dimensions
   #:normalize-image
   #:normalization-policy-max-pixels
   #:normalization-policy-max-dimension
   #:normalization-policy-max-bytes
   ;; request images
   #:+request-image-transform-version+
   #:request-image-variant-id
   #:read-request-image-file
   #:validate-image-request-target
   ;; storage
   #:normalized-image-path
   #:stored-file-path
   #:stored-file-object-path
   #:ensure-image-reference
   #:ensure-file-reference
   #:display-name
   #:trim-javascript-whitespace
   #:file-leaf-name
   #:prepare-image-file
   #:validate-image-file
   #:commit-prepared-image-file
   #:publish-immutable-object
   #:publish-immutable-object-stream
   #:publish-immutable-alias
   #:save-file-verbatim
   #:save-file-stream-verbatim
   #:read-file-stream-verbatim
   #:read-image-file
   #:file-stream-chunks
   #:+read-chunk-bytes+
   #:throw-if-aborted
   ;; the native service
   #:local-attachment-store
   #:make-local-attachment-store
   #:local-attachment-configuration
   #:local-attachment-root
   #:local-attachment-cache-root
   #:local-attachment-image-limits
   #:local-attachment-normalization-policy
   #:local-attachment-image-compression-concurrency
   #:local-attachment-compression))
