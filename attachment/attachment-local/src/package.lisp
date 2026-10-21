;;;; package.lisp --- package definition
;;;;
;;;; The attachment seam is imported rather than used, so every name this file
;;;; needs from it is visible in one place — except the service itself, which the
;;;; base class pins a name for.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: STORE.LISP publishes
;;;; immutable objects with `link', `fsync', and `chmod'.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.attachment.attachment-local
  (:use #:cl)
  (:import-from #:eikonal.harness.attachment.attachment
                #:attachment-store
                #:attachment-error
                #:attachment-error-code
                #:attachment-error-message
                #:is-attachment-error
                #:request-image-dimensions
                #:image-attachment-ref-attachment-id
                #:image-attachment-ref-media-type
                #:image-attachment-ref-bytes
                #:image-attachment-ref-width
                #:image-attachment-ref-height
                #:image-attachment-ref-name
                #:image-attachment-ref-original-dimensions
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
                #:stored-image-attachment-ref
                #:stored-image-attachment-data
                #:image-attachment-limits-max-image-bytes
                #:image-attachment-limits-max-images-per-message
                #:image-attachment-limits-max-message-image-bytes
                #:image-attachment-limits-max-image-pixels
                #:image-attachment-limits-max-image-dimension
                #:image-attachment-limits-media-types
                #:image-request-target-width
                #:image-request-target-height
                #:image-request-target-max-bytes
                #:attachment-store-image-limits
                #:attachment-store-validate-image
                #:attachment-store-validate-image-batch
                #:attachment-store-save-images
                #:attachment-store-save-image
                #:attachment-store-read-image
                #:attachment-store-image-host-path
                #:attachment-store-save-file
                #:attachment-store-save-file-stream
                #:attachment-store-read-file-stream
                #:attachment-store-file-host-path
                #:attachment-store-read-image-request)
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
   ;; deployment defaults, configurable through the plugin's schema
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
   #:+config-schema+
   #:validate-config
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
   ;; the provider
   #:local-attachment-store
   #:local-attachment-root
   #:local-attachment-cache-root
   #:local-attachment-normalization-policy
   #:local-attachment-image-compression-concurrency))
