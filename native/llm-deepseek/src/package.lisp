;;;; package.lisp --- package definition
;;;;
;;;; One package, because the original is one package.  Its files are split the
;;;; way upstream's are, and the accessors below are what a reader uses in place
;;;; of the original's property reads; the shapes are spelled out in the source
;;;; file headers.
;;;;
;;;; Three names are this port's own rather than the original's.  NO-HTTP-
;;;; TRANSPORT and the HTTP-RESPONSE-* readers are the transport seam, because
;;;; `fetch` is a platform global here and a host must supply one.  PARSE-SSE-
;;;; FRAMES is the framing `eventsource-parser` supplied; see SSE.LISP.
;;;;
;;;; The five branded id constructors of `file-id.ts` are not here, being
;;;; identity casts; DEEPSEEK-FILE-SCOPE is kept, because it computes a digest.
;;;;
;;;; MD5 is required rather than assumed, for the same reason
;;;; EIKONAL.HARNESS.SPILL.SPILL-LOCAL requires it: SBCL ships it as a contrib, and reading
;;;; the SB-MD5 package without loading it is a package error.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-md5))

(defpackage #:eikonal.harness.native.llm-deepseek
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-array
    #:schema-const
    #:schema-default
    #:schema-max
    #:schema-min
    #:schema-number
    #:schema-object
    #:schema-required
    #:schema-role
    #:schema-step
    #:schema-string
    #:schema-union
    #:schema-validate
    #:validation-error)
  ;; The service names are imported rather than written with a package prefix:
  ;; each is the symbol a context matches a service by, and two packages writing
  ;; the same spelling intern two different symbols.  See INDEX.LISP's header.
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.native.llm
                #:llm
                #:llm-error)
  (:import-from #:eikonal.harness.native.settings #:settings)
  (:import-from #:eikonal.harness.native.deepseek-llm-api-extensions #:deepseek-llm-api-extensions)
  (:export
   ;; the native service and its constructor arguments
   #:llm-deepseek-service
   #:make-llm-deepseek-service
   #:llm-deepseek-service-context
   #:llm-deepseek-service-configuration
   #:llm-deepseek-service-fetch
   #:llm-deepseek-service-settings
   #:llm-deepseek-service-credentials
   #:llm-deepseek-service-extensions
   #:llm-deepseek-service-attachments
   #:llm-deepseek-service-fs
   #:llm-deepseek-service-adapter
   #:llm-deepseek-service-settings-context
   ;; the service's dependency spelling, for a composition row
   #:+llm-deepseek-inject+
   ;; the transport seam, which the original takes from the platform
   #:no-http-transport
   #:http-response-status #:http-response-body #:http-response-header
   #:http-header-value #:http-response-ok-p
   ;; SSE framing, which the original takes from a third-party parser
   #:parse-sse-frames
   #:sse-frame-event #:sse-frame-data
   ;; plugin configuration
   #:llm-deepseek-config
   #:make-llm-deepseek-config
   #:llm-deepseek-config-protocol
   #:llm-deepseek-config-api-key-env
   #:llm-deepseek-config-base-url
   #:llm-deepseek-config-thinking
   #:llm-deepseek-config-reasoning-effort
   #:llm-deepseek-config-max-tokens
   #:llm-deepseek-config-default-context-window
   #:llm-deepseek-config-models
   #:llm-deepseek-config-stream-idle-timeout-ms
   #:llm-deepseek-config-max-request-files-bytes
   #:llm-deepseek-config-max-inline-request-image-bytes
   #:llm-deepseek-config-max-images-per-request
   #:llm-deepseek-config-image-offload-byte-quantum
   #:llm-deepseek-config-inline-image-offload-byte-quantum
   #:llm-deepseek-config-image-offload-count-quantum
   #:llm-deepseek-config-files-api-timeout-ms
   #:llm-deepseek-config-file-expires-after-seconds
   #:llm-deepseek-config-file-refresh-margin-seconds
   #:llm-deepseek-config-file-quota-cleanup-batch
   #:llm-deepseek-config-retry-policy
   #:llm-deepseek-config-fetch
   #:resolve-adapter-options
   #:+public-base-url+ #:+messages-base-url+
   ;; shared provider limits
   #:+default-stream-idle-timeout-ms+
   #:+default-context-window+
   #:+default-max-tokens+
   #:+default-max-inline-request-image-bytes+
   #:+default-image-offload-byte-quantum+
   #:+default-inline-image-offload-byte-quantum+
   #:+default-image-offload-count-quantum+
   #:+default-file-expiry-seconds+
   #:+default-file-refresh-margin-seconds+
   #:+default-file-quota-cleanup-batch+
   #:+default-files-api-timeout-ms+
   #:+default-models+
   #:+max-safe-integer+
   ;; the shared catalog and one resolution's connection facts
   #:catalog-model-id
   #:catalog-model-name
   #:catalog-model-description
   #:catalog-model-context-window
   #:catalog-model-max-tokens
   #:catalog-model-input-modalities
   #:catalog-model-badge
   #:catalog-model-image-pixel-budget
   #:catalog-model-image-max-bytes
   #:catalog-model-system-prompt-update
   #:connection-protocol
   #:connection-base-url
   #:connection-api-key-env
   #:connection-defaults
   #:connection-max-tokens
   #:connection-default-context-window
   #:connection-models
   #:connection-stream-idle-timeout-ms
   #:connection-max-request-files-bytes
   #:connection-max-inline-request-image-bytes
   #:connection-max-images-per-request
   #:connection-image-offload-byte-quantum
   #:connection-inline-image-offload-byte-quantum
   #:connection-image-offload-count-quantum
   #:connection-files-api-timeout-ms
   #:connection-file-policy
   #:connection-retry-policy
   #:request-defaults-thinking
   #:request-defaults-reasoning-effort
   ;; the operation-local hooks a registering plugin supplies
   #:adapter-options-options
   #:adapter-options-resolve-api-key
   #:adapter-options-resolve-user-id
   #:adapter-options-on-replay-degrade
   #:adapter-options-resolve-attachments
   #:adapter-options-resolve-image-access
   #:adapter-options-resolve-files
   #:adapter-options-prepare-extensions
   #:adapter-options-fetch
   ;; the attachment-store seam
   #:attachment-store-read-image-request
   ;; protocol-independent model metadata
   #:catalog-model-info
   #:model-info
   ;; vision-token accounting and request-image geometry
   #:deepseek-image-tokens
   #:deepseek-request-image-dimensions
   #:+patch-size+
   #:+max-image-tokens+
   #:+default-low-detail-image-pixel-budget+
   #:+default-max-images-per-request+
   #:+default-max-request-files-bytes+
   #:+default-request-image-max-bytes+
   #:+request-image-max-dimension+
   #:resolve-request-image-max-bytes
   #:resolve-request-image-target
   #:deepseek-image-request-pricing
   #:request-image-dimensions
   #:long-edge-dimensions
   #:projected-dimensions-width
   #:projected-dimensions-height
   #:request-image-target-max-bytes
   ;; the durable upload index
   #:deepseek-file-scope
   #:deepseek-upload-index
   #:make-deepseek-upload-index
   #:deepseek-upload-index-path
   #:deepseek-upload-index-get
   #:deepseek-upload-index-commit
   #:deepseek-upload-index-remove
   #:deepseek-upload-index-clear
   #:upload-index-discarded
   #:upload-index-discarded-path
   #:upload-index-discarded-cause
   #:upload-index-commit-record
   #:upload-index-commit-accepted
   #:upload-record-scope
   #:upload-record-attachment-id
   #:upload-record-variant-id
   #:upload-record-file-id
   #:upload-record-bytes
   #:upload-record-created-at
   #:upload-record-expires-at
   ;; the Files API client
   #:+min-file-expiry-seconds+
   #:+max-file-expiry-seconds+
   #:+max-file-upload-bytes+
   #:+max-stored-file-bytes+
   #:+max-stored-file-count+
   #:deepseek-files-client
   #:make-deepseek-files-client
   #:deepseek-files-client-upload
   #:deepseek-files-client-list
   #:deepseek-files-client-retrieve
   #:deepseek-files-client-delete
   #:deepseek-files-error
   #:deepseek-files-error-detail
   #:is-files-quota-error
   #:file-object-id
   #:file-object-bytes
   #:file-object-created-at
   #:file-object-filename
   #:file-object-purpose
   #:file-object-expires-at
   #:file-page-data
   #:file-page-first-id
   #:file-page-last-id
   #:file-page-has-more
   ;; upload reuse, invalidation, and quota recovery
   #:+max-image-bytes+
   #:deepseek-file-store
   #:make-deepseek-file-store
   #:deepseek-file-store-ensure-uploaded
   #:deepseek-file-store-invalidate
   #:deepseek-file-store-release
   #:deepseek-file-store-reclaim-oldest-owned
   #:deepseek-file-store-release-all
   #:file-policy-expires-after-seconds
   #:file-policy-refresh-margin-seconds
   #:file-policy-quota-cleanup-batch
   #:file-connection-base-url
   #:file-connection-api-key
   #:file-connection-protocol
   #:file-reference-record
   #:file-reference-uploaded
   ;; one request's Files state
   #:file-resolution-failure
   #:request-files
   #:make-request-files
   #:request-files-begin-attempt
   #:request-files-resolve
   #:request-files-retry
   #:request-files-error-message
   #:image-wire-location-message
   #:image-wire-location-image
   ;; plugin-contributed top-level fields
   #:prepare-request-extensions
   ;; the shared Messages endpoint policy
   #:+messages-files-beta+
   #:messages-api-root
   ;; chat-completions wire vocabulary
   #:+done+
   #:serialize-messages
   #:serialize-request
   #:serialize-messages-with-images
   #:serialize-request-with-images
   #:image-serialization-options
   #:chat-translate
   #:map-finish-reason
   #:map-usage
   #:http-error-code
   #:chat-completions-adapter
   #:make-chat-completions-adapter
   ;; Messages wire vocabulary
   #:messages-serialize
   #:messages-translate
   #:messages-provider-error
   #:messages-provider-error-detail
   #:messages-object
   #:messages-replay-state
   #:messages-read-replay
   #:replay-block-type
   #:replay-block-signature
   #:messages-prepare-images
   #:messages-inline-images
   #:messages-prepare-file-ids
   #:deepseek-messages-adapter
   #:make-deepseek-messages-adapter
   ;; protocol selection
   #:deepseek-adapter
   #:make-deepseek-adapter
   ;; the refusals this module authors itself
   #:llm-deepseek-error #:llm-deepseek-error-code
   #:catalog-image-detail-unsupported-error
   #:catalog-model-id-empty-error
   #:catalog-model-name-empty-error
   #:catalog-model-name-empty-error-id
   #:catalog-model-positive-integer-error
   #:catalog-model-positive-integer-error-id
   #:catalog-model-positive-integer-error-field
   #:catalog-model-modalities-empty-error
   #:catalog-model-modalities-empty-error-id
   #:catalog-model-modality-unknown-error
   #:catalog-model-modality-unknown-error-id
   #:catalog-model-modality-duplicate-error
   #:catalog-model-modality-duplicate-error-id
   #:catalog-model-text-only-image-limits-error
   #:catalog-model-text-only-image-limits-error-id
   #:catalog-model-image-pixel-budget-error
   #:catalog-model-image-pixel-budget-error-id
   #:catalog-model-image-max-bytes-error
   #:catalog-model-image-max-bytes-error-id
   #:catalog-model-system-prompt-update-error
   #:catalog-model-system-prompt-update-error-id
   #:catalog-model-duplicate-error
   #:catalog-model-duplicate-error-id
   #:unsupported-protocol-error
   #:reasoning-effort-with-thinking-disabled-error
   #:reasoning-effort-invalid-error
   #:thinking-mode-invalid-error
   #:default-context-window-invalid-error
   #:configuration-not-positive-safe-integer-error
   #:configuration-not-positive-safe-integer-error-name
   #:configuration-not-positive-finite-error
   #:configuration-not-positive-finite-error-name
   #:configuration-exceeds-cap-error
   #:configuration-exceeds-cap-error-name
   #:configuration-exceeds-cap-error-cap
   #:configuration-not-in-range-error
   #:configuration-not-in-range-error-name
   #:configuration-not-in-range-error-low
   #:configuration-not-in-range-error-high
   #:file-refresh-margin-invalid-error
   #:messages-base-url-invalid-error
   #:missing-http-transport-error
   #:attachment-store-read-error
   #:attachment-store-read-error-store
   #:image-token-grid-unavailable-error
   #:image-token-grid-unavailable-error-width
   #:image-token-grid-unavailable-error-height
   #:image-resize-nonconvergence-error
   #:image-resize-nonconvergence-error-width
   #:image-resize-nonconvergence-error-height
   ;; the transport boundary (P4)
   #:transport-failure
   #:transport-failure-endpoint
   #:transport-failure-operation
   #:transport-disconnect-error
   #:transport-timeout-error
   #:transport-timeout-error-phase
   #:transport-stream-truncated-error
   #:make-transport-failure
   #:retry-transport-request
   #:use-transport-fallback))
