;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose root
;;;; re-exports `types.ts' and whose subpath outlets expose `config.ts',
;;;; `region.ts', and `summarizer.ts'.  A Common Lisp package has no subpath
;;;; exports, so everything the module publishes is exported from here.
;;;;
;;;; The session log, the agent handle, the LLM vocabulary, and the compaction
;;;; seam are imported rather than `:use'd — a handful of names is not a
;;;; vocabulary to adopt wholesale — the reading
;;;; EIKONAL.HARNESS.CORE.SESSION and EIKONAL.HARNESS.COMPACTION.COMPACTION-IMAGE-OFFLOAD
;;;; already take.  `CORDIS' stays qualified: what the service reaches for is the
;;;; owning context of the injected LLM runtime, not the framework's registry.
;;;;
;;;; Two seams are imported rather than re-authored:
;;;;
;;;;   +COMPACTION-SERVICE-NAME+ and the protocol generics come from the native
;;;;     seam, EIKONAL.HARNESS.NATIVE.COMPACTION.  The constant is imported, not
;;;;     redefined, because it is the key a consumer resolves the engine by and
;;;;     two packages spelling the same name intern two different symbols.  The
;;;;     composition maps this native service to that exact symbol, so both sides
;;;;     must name one symbol.  The generics are the native seam's own, so the
;;;;     methods in INDEX.LISP specialize the same functions a native consumer
;;;;     calls.
;;;;
;;;;   the token-meter vocabulary is imported, not redefined
;;;;     `@deepseek-ai/dsh-token-meter' is not ported; the substitute seam lives
;;;;     in EIKONAL.HARNESS.COMPACTION.COMPACTION-BASIC's METER.LISP, and the real
;;;;     provider (EIKONAL.HARNESS.LLM.TOKEN-METER) subclasses that class and
;;;;     implements those two generic functions.  A native copy of the generic
;;;;     would dispatch on a different symbol and never reach the provider, so
;;;;     the native service consumes the shared symbols and re-exports them.  The
;;;;     meter is a constructor argument, not a service the engine resolves.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.

(defpackage #:eikonal.harness.native.compaction-basic
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.compaction
                #:+compaction-service-name+
                #:compaction-engine-compact-if-needed
                #:compaction-engine-compact-now
                #:compaction-engine-compact-region
                #:compaction-id
                #:compact-checkpoint-source
                #:tool-pairing-balanced-before
                #:tool-pairing-balanced-after
                #:manual-compaction-error
                #:compaction-result-compaction-id
                #:compaction-result-source-command-id
                #:compaction-result-start-seq
                #:compaction-result-summary-seq
                #:compaction-result-end-seq
                #:compaction-result-summary
                #:compaction-result-shadowed-range
                #:compaction-result-shadowed-seqs
                #:compaction-result-shadowed-token-count)
  (:import-from #:eikonal.harness.core.session
                #:session
                #:session-id
                #:session-at
                #:session-next-seq
                #:session-append
                #:session-surface
                #:session-derive-event-message
                #:session-derive-messages
                #:session-request-header
                #:surface-manager-nodes
                #:surface-manager-replace-generation
                #:event-seq
                #:event-type
                #:event-data
                #:turn-start-event-turn
                #:make-replace-surface-op
                #:+sessions-service-name+
                #:session-store-flush)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session
                #:agent-options
                #:agent-options-provider
                #:agent-options-model
                #:agent-run-maintenance
                #:+agents-service-name+)
  (:import-from #:eikonal.harness.native.llm
                ;; The service name the `llm' registration is provided under.  A
                ;; symbol of this package's own spelling would never match it: a
                ;; context resolves a name by identity, so the constant below has
                ;; to hold the seam's own symbol.
                #:llm
                #:create-user-message
                #:create-message
                #:content-block-type
                #:message-content
                #:content-has-image
                #:make-block-assembler
                #:assembler-push
                #:assembler-blocks
                #:assembler-usage
                #:assembler-finish
                #:finish-reason-kind
                #:finish-reason-failure
                #:llm-failure-message
                #:llm-failure-code
                #:llm-stream
                #:llm-resolve-model-info
                #:make-llm-error
                #:error-chain
                #:+context-window-exceeded-code+)
  (:import-from #:eikonal.harness.native.compaction-tool-result-pruner
                ;; The optional pruner's service name and its prune-session entry
                ;; point, for the same identity reason as `#:llm' above: a symbol
                ;; of this package's own spelling would never match the
                ;; registration.
                #:+tool-result-pruner-service-name+
                #:tool-result-pruner-prune-session)
  (:import-from #:eikonal.harness.compaction.compaction-basic
                ;; The shared conversation-meter seam (see the header).  The
                ;; engine takes a meter instance as a constructor argument, so it
                ;; reaches these generic functions directly; the class and the
                ;; measurement readers are re-exported for a test or a composition
                ;; that builds one.
                #:+token-meter-service-name+
                #:token-meter
                #:token-meter-measure
                #:token-meter-estimate-message
                #:make-token-measurement
                #:make-token-measurement-node
                #:token-measurement-nodes
                #:token-measurement-total-tokens
                #:token-measurement-node-seq
                #:token-measurement-node-tokens
                #:token-measurement-node-heuristic-tokens)
  (:import-from #:eikonal.harness.util.values
                #:deep-freeze
                #:deep-equal-json
                #:assert-never)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:fuse-abort-signals)
  (:export
   ;; index.ts: the service and its summarize hook
   #:basic-compaction-engine
   #:make-basic-compaction-engine
   #:compaction-engine-summarize
   #:basic-compaction-engine-configuration
   #:basic-compaction-engine-llm
   #:basic-compaction-engine-meter
   #:basic-compaction-engine-sessions
   #:basic-compaction-engine-pruner
   #:basic-compaction-engine-on
   #:basic-compaction-engine-on-prepend
   #:basic-compaction-engine-log
   #:basic-compaction-engine-warn
   #:basic-compaction-engine-recover
   #:basic-compaction-engine-disposers

   ;; the service name and the row's inject spelling
   #:+compaction-service-name+
   #:+compaction-inject+

   ;; config.ts: load-time validation and routed-model policy resolution
   #:resolve-config
   #:validate-config
   #:resolve-target-policy
   #:resolve-compact-spec

   ;; types.ts: the resolved shapes
   #:resolved-config-threshold-ratio
   #:resolved-config-retain-ratio
   #:resolved-config-retain-tokens
   #:resolved-config-summarization-provider
   #:resolved-config-summarization-model
   #:resolved-config-max-tokens
   #:resolved-config-headroom-tokens
   #:resolved-config-compaction-retries
   #:resolved-config-max-overflow-retries
   #:resolved-config-model-policies
   #:resolved-config-auto
   #:resolved-target-policy-target
   #:resolved-target-policy-threshold-ratio
   #:resolved-target-policy-retain-ratio
   #:resolved-target-policy-retain-tokens
   #:resolved-target-policy-summarization-provider
   #:resolved-target-policy-summarization-model
   #:resolved-target-policy-max-tokens
   #:resolved-target-policy-compaction-retries
   #:resolved-target-policy-max-overflow-retries
   #:resolved-compact-spec-target
   #:resolved-compact-spec-context-window
   #:resolved-compact-spec-threshold-ratio
   #:resolved-compact-spec-threshold-tokens
   #:resolved-compact-spec-retain-tokens
   #:resolved-compact-spec-summarization-provider
   #:resolved-compact-spec-summarization-model
   #:resolved-compact-spec-max-tokens
   #:resolved-compact-spec-compaction-retries
   #:resolved-compact-spec-max-overflow-retries

   ;; the shared meter.lisp seam, re-exported
   #:+token-meter-service-name+
   #:token-meter
   #:token-meter-measure
   #:token-meter-estimate-message
   #:make-token-measurement
   #:make-token-measurement-node
   #:token-measurement-nodes
   #:token-measurement-total-tokens
   #:token-measurement-node-seq
   #:token-measurement-node-tokens
   #:token-measurement-node-heuristic-tokens

   ;; summarizer.ts: the default one-shot summarization call and framing
   #:summarize-with-llm
   #:frame-summary
   #:+compaction-instruction+
   #:+checkpoint-preamble+
   #:+summary-open-tag+
   #:+summary-close-tag+

   ;; region.ts: retention selection and the log-recorded transaction
   #:select-compactable-range
   #:compact-surface-region
   #:assert-no-active-compaction

   ;; index.ts: the optional model-free pruning seam
   #:+tool-result-pruner-service-name+
   #:tool-result-pruner-prune-session

   ;; the refusals this package authors itself
   #:compaction-failed
   #:compaction-failed-cause
   #:compaction-basic-error
   #:compaction-basic-error-code
   #:config-unknown-key-error
   #:config-unknown-key-error-name
   #:config-unknown-key-error-key
   #:config-auto-type-error
   #:config-auto-type-error-name
   #:config-retention-ratio-error
   #:config-retention-ratio-error-name
   #:config-retention-ratio-error-retain-ratio
   #:config-retention-ratio-error-threshold-ratio
   #:config-model-policies-type-error
   #:config-duplicate-model-policy-error
   #:config-duplicate-model-policy-error-provider
   #:config-duplicate-model-policy-error-model
   #:config-model-policy-shape-error
   #:config-model-policy-shape-error-name
   #:config-provider-error
   #:config-provider-error-name
   #:config-model-error
   #:config-model-error-name
   #:config-retention-exclusive-error
   #:config-retention-exclusive-error-name
   #:config-ratio-error
   #:config-ratio-error-name
   #:config-ratio-error-value
   #:config-non-negative-integer-error
   #:config-non-negative-integer-error-name
   #:config-non-negative-integer-error-value
   #:config-positive-integer-error
   #:config-positive-integer-error-name
   #:config-positive-integer-error-value
   #:config-summarization-provider-type-error
   #:config-summarization-provider-type-error-name
   #:config-summarization-model-type-error
   #:config-summarization-model-type-error-name
   #:config-summarization-pair-error
   #:config-summarization-pair-error-name
   #:target-pressure-config-error
   #:target-pressure-config-error-target-key
   #:target-pressure-config-error-message
   #:region-surface-mismatch-error
   #:region-no-open-turn-error
   #:region-surface-changed-error
   #:region-surface-changed-error-message
   #:region-start-not-found-error
   #:region-start-not-found-error-start
   #:region-end-not-found-error
   #:region-end-not-found-error-end
   #:region-reversed-range-error
   #:region-reversed-range-error-start
   #:region-reversed-range-error-start-index
   #:region-reversed-range-error-end
   #:region-reversed-range-error-end-index
   #:region-unbalanced-start-error
   #:region-unbalanced-start-error-start
   #:region-unbalanced-end-error
   #:region-unbalanced-end-error-end
   #:region-summary-not-smaller-error
   #:region-summary-not-smaller-error-framed-tokens
   #:region-summary-not-smaller-error-shadowed-tokens
   #:region-no-result-error
   #:compaction-above-threshold-error
   #:compaction-above-threshold-error-attempts
   #:compaction-above-threshold-error-total-tokens
   #:compaction-above-threshold-error-threshold-tokens
   #:no-summarization-target-error
   #:summarization-truncated-error
   #:summarization-empty-error
   #:missing-token-meter-error))
