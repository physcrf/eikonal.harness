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

;;;; This is the P3 protocol-swap port of EIKONAL.HARNESS.LLM.LLM.  The
;;;; vocabulary is copied and re-homed; four families are imported from the
;;;; legacy package because their identity is what makes the transition work:
;;;;
;;;;   LLM is the key a consumer resolves the service by.  It is imported and
;;;;     re-exported so the adapter's `:provide' mapping and every consumer
;;;;     name one symbol.
;;;;   HARNESS.ERROR and its readers are the base every refusal family in the
;;;;     checkout already extends; a second class under this package would be
;;;;     an unrelated type no shared HANDLER-CASE could catch.
;;;;   LLM-ERROR, MAKE-LLM-ERROR, LLM-ERROR-FAILURE, and the accessors are
;;;;     shared for the same reason: a legacy consumer that catches the legacy
;;;;     class must catch what this package signals, and a native consumer must
;;;;     catch what a legacy provider signals.
;;;;
;;;; The adapter protocol, the message and tool vocabulary, and the service
;;;; implementation are copied.  Both directions of the protocol are bridged at
;;;; the end of SERVICE.LISP, so a legacy adapter still dispatches for a native
;;;; service and a native adapter still dispatches for the legacy service.

(defpackage #:eikonal.harness.native.llm
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.llm.llm
                ;; the key a consumer resolves the service by
                #:llm
                ;; the shared harness error base and its readers
                #:harness.error
                #:harness.error.code
                #:harness.error.message
                #:harness.error.cause
                ;; the shared typed LLM error and its constructor/readers
                #:llm-error
                #:llm-error-status
                #:llm-error-provider-retry-after-ms
                #:llm-error-request-id
                #:llm-error-offload-images
                #:make-llm-error
                #:llm-error-failure
                #:assert-usable-api-key)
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
   ;; the typed LLM error
   #:llm-error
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
   #:llm-runtime-disposers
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
