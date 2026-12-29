;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with eleven source modules: `index.ts' carries
;;;; the service, `estimate.ts' the fixed estimator, `surface-fold.ts' the
;;;; positional plan/commit, `route-pricing.ts' the request-time attachment
;;;; pricing, `surface-projection.ts' the O(1) pressure fold, `usage-projection.ts'
;;;; and `breakdown-projection.ts' the projection units, `turn-usage.ts' the pure
;;;; per-turn accounting, `projection.ts' and `types.ts' pure declarations, and
;;;; `client.ts' a pure re-export.  A Common Lisp package has no subpath exports,
;;;; so everything the module publishes is exported from here.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the session seam the event readers and canonicalization, the
;;;; projection seam the definition builder and its registration, the llm seam the
;;;; stream readers and the two request-time pricing lookups, the values seam the
;;;; lossless snapshot and freeze, and the compaction seam's `token-meter'
;;;; service class with the two generics this package implements.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  HOST is not imported:
;;;; the registration context and the projection registry are constructor
;;;; arguments, so the service resolves no service through a context.

(defpackage #:eikonal.harness.native.token-meter
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
                #:defconfig
                #:schema-array
                #:schema-boolean
                #:schema-const
                #:schema-min
                #:schema-natural
                #:schema-number
                #:schema-object
                #:schema-step
                #:schema-union)
  (:import-from #:eikonal.harness.util.values
                #:deep-freeze
                #:snapshot-json-value)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-p
                #:json-parse
                #:json-stringify)
  (:import-from #:eikonal.harness.native.session
                #:canonical-header
                #:derive-event-message
                #:event-data
                #:event-seq
                #:event-surface-op
                #:event-type
                #:header-equals
                #:is-surface-event
                #:session-at
                #:session-log-offset
                #:session-next-seq
                #:session-seq
                #:message-event-stream
                #:request-header-event-header)
  (:import-from #:eikonal.harness.native.session-projection
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:make-projection-definition
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.native.llm
                #:assemble-assistant-stream
                #:assembler-blocks
                #:content-block-type
                #:last-assistant-stream-chunk
                #:llm-file-request-text
                #:llm-image-request-pricing
                #:message-content
                #:message-role
                #:message-source
                #:message-source-model
                #:message-source-provider
                #:token-usage-cache-read-tokens
                #:token-usage-cache-write-tokens
                #:token-usage-input-tokens
                #:token-usage-output-tokens
                #:token-usage-reasoning-tokens
                #:token-usage-total-tokens)
  (:import-from #:eikonal.harness.native.compaction-basic
                #:+token-meter-service-name+
                #:make-token-measurement
                #:make-token-measurement-node
                #:token-meter-estimate-message
                #:token-meter-measure)
  (:export
   ;; the estimator
   #:+chars-per-token+
   #:+cjk-token-hundredths+
   #:+word-token-hundredths+
   #:+dense-character-hundredths+
   #:+punctuation-token-hundredths+
   #:+script-switch-token-hundredths+
   #:+block-overhead+
   #:+role-overhead+
   #:+system-role-overhead+
   #:+tool-call-overhead+
   #:+tool-call-argument-key-tokens+
   #:+tool-call-scalar-base-tokens+
   #:+tool-call-array-base-tokens+
   #:+tool-call-nested-key-tokens+
   #:+tool-call-nested-object-base-tokens+
   #:+tool-call-array-value-base-tokens+
   #:+tool-call-literal-tokens+
   #:+tool-schema-overhead+
   #:+tool-schema-density-hundredths+
   #:estimate-text-tokens
   #:estimate-structural-block
   #:estimate-content
   #:estimate-system-message
   #:estimate-message
   #:estimate-tools-tokens

   ;; the surface plan/commit and route pricing
   #:make-meter-surface-node
   #:meter-surface-node-seq
   #:meter-surface-node-heuristic-tokens
   #:meter-surface-node-image-structural-tokens
   #:meter-surface-node-file-structural-tokens
   #:meter-surface-node-images
   #:meter-surface-node-files
   #:plan-surface-tokens
   #:commit-surface-tokens
   #:price-surface

   ;; the pressure fold
   #:make-shadow-price-claim
   #:shadow-price-claim-start
   #:shadow-price-claim-end
   #:shadow-price-claim-tokens
   #:fold-surface-projection

   ;; the three projection units
   #:+token-usage-projection-key+
   #:+context-pressure-projection-key+
   #:+context-breakdown-projection-key+
   #:+token-usage-projection-definition+
   #:+context-pressure-projection-definition+
   #:+context-breakdown-projection-definition+

   ;; per-turn accounting
   #:derive-turn-token-usage

   ;; the service, its constructor arguments, and the seam's key
   #:+token-meter-runtime-plugin-name+
   #:+token-meter-service-name+
   #:token-meter-config
   #:make-token-meter-config
   #:token-meter-service
   #:make-token-meter-service
   #:token-meter-service-context
   #:token-meter-service-registry
   #:token-meter-service-llm
   #:token-meter-service-configuration
   #:token-meter-runtime-measure
   #:token-meter-runtime-estimate-message
   #:token-meter-runtime-context-pressure

   ;; the refusals this module authors itself
   #:token-meter-error
   #:token-meter-error-message))
