;;;; package.lisp --- package definition
;;;;
;;;; The vocabulary is the original's, translated to CL data.  A TypeScript
;;;; interface has no runtime presence, so each one is a plist here and the
;;;; accessors below are what a reader uses in place of the original's property
;;;; reads.  The shapes are spelled out in TYPES.LISP's header.
;;;;
;;;; The five branded-id constructors of `brand.ts` are not here.  See
;;;; TYPES.LISP's header for why.
;;;;
;;;; Names follow the file that owns them: a message reader is MESSAGE-*, a
;;;; content block reader CONTENT-BLOCK-*, a stream chunk reader STREAM-CHUNK-*.
;;;; Where one plist serves two upstream types (a `chunk` record is also a
;;;; TimedStreamChunk) there is one reader group rather than two.

;;;; This package is the one owner of the provider-neutral LLM vocabulary.
;;;; The definitions were copied out of EIKONAL.HARNESS.LLM.LLM during the P3
;;;; migration; that legacy package is now retired, so the service key LLM, the
;;;; HARNESS.ERROR base and its readers, the typed LLM error, the adapter
;;;; protocol, and the message/tool/stream vocabulary all live here.

(defpackage #:eikonal.harness.native.llm
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-array
    #:schema-const
    #:schema-default
    #:schema-max
    #:schema-min
    #:schema-number
    #:schema-object
    #:schema-required
    #:schema-step
    #:schema-string
    #:schema-union)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  ;; The two attachment-store operations this seam consumes are the native
  ;; attachment seam's own generics.  Importing them rather than defining a
  ;; private copy is what makes a provider's method visible here: a plain class
  ;; may specialize them without inheriting the seam's abstract service.
  (:import-from #:eikonal.harness.native.attachment
                #:attachment-store-image-host-path
                #:attachment-store-file-host-path)
  (:export
   ;; a message and its source
   #:message-id
   #:message-role
   #:message-content
   #:message-source
   #:message-source-kind
   #:message-source-plugin
   #:message-source-provider
   #:message-source-model
   #:message-source-replay-state
   #:message-source-call-id
   #:message-source-form
   #:message-source-sections
   #:message-source-summary

   ;; typed messages
   #:message
   #:typed-message
   #:message-p
   #:raw-message
   #:user-message
   #:system-message
   #:assistant-message
   #:developer-message
   #:tool-result-message
   #:message-raw
   #:message-tool-call-id
   #:message-is-error
   #:decode-message
   #:encode-message
   #:make-user-message
   #:make-developer-message
   #:make-assistant-message
   #:make-system-message
   #:make-tool-result-message

   ;; typed content blocks
   #:tool-call-block
   #:tool-call-block-p
   #:tool-call-block-raw
   #:decode-tool-call-block
   #:encode-tool-call-block

   ;; typed streaming chunks
   #:stream-chunk
   #:raw-stream-chunk
   #:stream-chunk-raw
   #:decode-stream-chunk
   #:encode-stream-chunk
   #:context-snapshot-section-name
   #:context-snapshot-section-text
   ;; message construction
   #:+context-summary-max-chars+
   #:bound-context-summary
   #:freeze-message
   #:create-message
   #:create-user-message
   #:make-request-user-input
   #:request-user-input-p
   #:validate-request-message
   #:create-tool-message
   #:create-assistant-message
   #:create-system-message
   #:create-tool-result-message
   ;; content blocks
   #:content-block-type
   #:content-block-text
   #:content-block-attachment
   #:content-block-offloaded-p
   #:content-block-id
   #:content-block-name
   #:content-block-arguments
   #:content-block-tool-call-id
   #:content-block-content
   #:content-block-error-p
   ;; attachment references, whose shapes dsh-attachment owns upstream
   #:attachment-ref-attachment-id
   #:attachment-ref-name
   #:attachment-ref-bytes
   #:attachment-ref-width
   #:attachment-ref-height
   #:attachment-ref-media-type
   ;; content helpers
   #:resolve-image-attachment-access
   #:image-attachment-access-readonly-path
   #:text-only-image-text
   #:request-image-handle-text
   #:offloaded-image-text
   #:content-has-image
   #:content-has-file
   #:file-handle-text
   #:project-files-to-text
   #:project-tool-updates
   #:create-developer-message
   #:project-offloaded-images
   #:required-image-offload
   #:project-images-for-text-model
   ;; stream chunks
   #:stream-chunk-type
   #:stream-chunk-index
   #:stream-chunk-block-type
   #:stream-chunk-text
   #:stream-chunk-id
   #:stream-chunk-name
   #:stream-chunk-arguments-delta
   #:stream-chunk-block
   #:stream-chunk-usage
   #:stream-chunk-reason
   #:stream-chunk-replay-state
   #:finish-reason-kind
   #:finish-reason-failure
   #:token-usage-input-tokens
   #:token-usage-output-tokens
   #:token-usage-total-tokens
   #:token-usage-cache-read-tokens
   #:token-usage-cache-write-tokens
   #:token-usage-reasoning-tokens
   #:replay-envelope-response
   #:replay-envelope-blocks
   #:llm-failure-message
   #:llm-failure-code
   #:llm-failure-status
   #:llm-failure-provider-retry-after-ms
   #:llm-failure-request-id
   #:llm-failure-offload-images
   ;; the assembler
   #:block-assembler
   #:make-block-assembler
   #:assembler-push
   #:assembler-blocks
   #:assembler-interrupted-blocks
   #:assembler-usage
   #:assembler-finish
   #:assembler-replay-state
   #:assembler-message
   ;; the compact attempt stream
   #:assistant-stream-accumulator
   #:make-assistant-stream-accumulator
   #:accumulator-push
   #:accumulator-snapshot
   #:record-type
   #:record-time
   #:record-chunk
   #:record-time0
   #:record-index
   #:record-dt
   #:record-texts
   #:record-id
   #:record-name
   #:record-args
   #:expand-assistant-stream
   #:assemble-assistant-stream
   #:is-token-delta
   #:is-visible-chunk
   #:chunk-has-visible-text
   #:run-first-token-time
   #:run-first-visible-time
   #:assistant-stream-first-token-time
   #:assistant-stream-has-visible-content
   #:assistant-stream-has-visible-text
   #:last-assistant-stream-chunk
   #:assistant-stream-chunks
   #:join-assistant-stream-text
   ;; retry policy
   #:+retry-policy-schema+
   #:resolve-retry-policy
   #:retry-policy-mode
   #:retry-policy-max-retries
   #:retry-policy-retryable-codes
   #:retry-policy-initial-delay-ms
   #:retry-policy-max-delay-ms
   #:retry-policy-jitter-ratio
   ;; errors
   #:harness.error
   #:define-harness-error
   #:harness-error-registrations
   #:harness-error-registration-name
   #:harness-error-registration-code
   #:harness-error-registration-abstract
   #:harness-error-registration-dynamic
   #:harness.error.code
   #:harness.error.message
   #:harness.error.cause
   #:+context-window-exceeded-code+
   #:+quota-exceeded-code+
   #:+empty-response-code+
   #:+invalid-credential-code+
   #:+image-offload-required-code+
   #:is-context-window-exceeded-error
   #:is-quota-exceeded-error
   #:is-harness-error
   #:error-chain
   ;; the refusals this module authors itself
   #:llm-vocabulary-error
   #:llm-vocabulary-error-code
   #:assistant-stream-time-not-safe-integer-error
   #:assistant-stream-time-not-safe-integer-error-value
   #:assistant-stream-index-not-safe-integer-error
   #:assistant-stream-index-not-safe-integer-error-label
   #:assistant-stream-chunk-not-lossless-error
   #:assistant-stream-text-not-string-error
   #:assistant-stream-text-not-string-error-type
   #:tool-call-delta-member-not-string-error
   #:tool-call-delta-member-not-string-error-member
   #:assistant-stream-dt-not-safe-integers-error
   #:assistant-stream-dt-not-safe-integers-error-label
   #:assistant-stream-dt-length-error
   #:assistant-stream-dt-length-error-label
   #:assistant-stream-member-times-not-safe-integers-error
   #:assistant-stream-member-times-not-safe-integers-error-label
   #:assistant-stream-record-not-object-error
   #:assistant-stream-record-keys-error
   #:assistant-stream-record-keys-error-type
   #:assistant-stream-record-keys-error-keys
   #:assistant-stream-texts-not-string-array-error
   #:assistant-stream-texts-not-string-array-error-type
   #:assistant-stream-texts-empty-error
   #:assistant-stream-texts-empty-error-type
   #:tool-call-chunks-args-not-string-array-error
   #:tool-call-chunks-args-empty-error
   #:tool-call-chunks-member-not-non-empty-string-error
   #:tool-call-chunks-member-not-non-empty-string-error-member
   #:assistant-stream-raw-chunk-not-lossless-error
   #:assistant-stream-record-unsupported-error
   #:assistant-stream-record-unsupported-error-type
   #:block-assembler-invariant-error
   #:block-assembler-invariant-error-index
   #:incomplete-block-type-error
   #:incomplete-block-type-error-block-type
   #:retry-policy-unknown-key-error
   #:retry-policy-unknown-key-error-path
   #:retry-policy-unknown-key-error-key
   #:retry-policy-delay-not-positive-finite-error
   #:retry-policy-delay-not-positive-finite-error-path
   #:retry-policy-delay-not-positive-finite-error-member
   #:retry-policy-delay-order-error
   #:retry-policy-delay-order-error-path
   #:retry-policy-jitter-ratio-error
   #:retry-policy-jitter-ratio-error-path
   #:retry-policy-max-retries-error
   #:retry-policy-max-retries-error-path
   #:retry-policy-codes-empty-error
   #:retry-policy-codes-empty-error-path
   #:retry-policy-codes-not-strings-error
   #:retry-policy-codes-not-strings-error-path
   #:retry-policy-codes-duplicate-error
   #:retry-policy-codes-duplicate-error-path
   #:retry-policy-mode-error
   #:retry-policy-mode-error-path
   #:message-not-lossless-error
   #:message-not-lossless-error-message
   #:llm-error-member-not-non-empty-string-error
   #:llm-error-member-not-non-empty-string-error-member
   #:llm-error-status-not-in-range-error
   #:llm-error-retry-after-not-positive-finite-error
   #:adapter-stream-not-implemented-error
   #:adapter-stream-not-implemented-error-adapter-class
   ;; the service boundary's recoverable failures (P4)
   #:retry-model-request
   #:use-fallback-chunks
   #:llm-service-unavailable-error
   #:llm-service-unavailable-error-name
   #:llm-service-unavailable-error-cause
   #:provider-request-failed
   #:provider-request-failed-provider
   #:provider-request-failed-model
   #:provider-request-failed-failure
   #:provider-request-failed-cause
   #:provider-request-failed-attempt
   ;; the typed LLM error
   #:llm-error
   #:llm-error-status
   #:llm-error-provider-retry-after-ms
   #:llm-error-request-id
   #:llm-error-offload-images
   #:make-llm-error
   #:llm-error-failure
   #:assert-usable-api-key
   ;; normalizing a thrown adapter failure
   #:normalize-llm-failure
   ;; call configuration
   #:call-config-equals
   #:+call-control-keys+
   #:merge-call-controls
   #:apply-call-configuration
   #:resolve-call-config
   #:mark-agent-loop-request
   #:is-agent-loop-request
   ;; api keys
   #:normalize-api-key
   ;; attribution
   #:+app-identity+
   #:app-identity-product
   #:app-identity-version
   #:app-identity-url
   #:user-agent
   #:attribution-headers
   ;; the service: the adapter seam
   #:llm-adapter
   #:adapter-provider-info
   #:adapter-provider-retry-policy
   #:adapter-image-request-pricing
   #:adapter-list-models
   #:adapter-resolve-model
   #:adapter-prepare-call
   #:adapter-stream
   ;; the service: the attachment and filesystem seams
   #:attachment-store-image-host-path
   #:attachment-store-file-host-path
   #:filesystem-process-path-from-host-path
   ;; the service itself, registered under this name
   #:llm
   #:llm-runtime
   #:make-llm-runtime
   #:llm-runtime-context
   #:llm-runtime-attachments
   #:llm-runtime-filesystem
   #:llm-register-adapter
   #:llm-list-providers
   #:llm-provider-retry-policy
   #:llm-image-request-pricing
   #:llm-register-configurable-providers
   #:llm-list-configurable-providers
   #:llm-register-model-discovery
   #:llm-discover-models
   #:llm-list-models
   #:llm-resolve-model-info
   #:llm-resolve-call-config
   #:llm-prepare-call
   #:llm-file-request-text
   #:llm-stream))
