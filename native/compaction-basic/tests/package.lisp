;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the backend through its own package, the seam through
;;;; EIKONAL.HARNESS.COMPACTION.COMPACTION, and the mount through the compat
;;;; bridge: NATIVE-CONTEXT-PLUGIN mounts the constructed service with
;;;; `:provide nil`, and HOST-SERVICE resolves the LLM runtime the fixture
;;;; injects.  The shared token-meter seam is reached through the re-exports this
;;;; package re-exports, so the stub meter subclasses the same class and
;;;; implements the same generic functions as the real provider.

(defpackage #:eikonal.harness.native.compaction-basic/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.compaction-basic
                #:resolve-config
                #:validate-config
                #:resolve-target-policy
                #:resolve-compact-spec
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
                #:resolved-compact-spec-threshold-tokens
                #:resolved-compact-spec-retain-tokens
                #:resolved-compact-spec-context-window
                #:resolved-compact-spec-summarization-provider
                #:resolved-compact-spec-summarization-model
                #:resolved-compact-spec-max-tokens
                #:resolved-compact-spec-compaction-retries
                #:resolved-compact-spec-max-overflow-retries
                #:make-basic-compaction-engine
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
                #:summarize-with-llm
                #:frame-summary
                #:+compaction-instruction+
                #:+checkpoint-preamble+
                #:+summary-open-tag+
                #:+summary-close-tag+
                #:select-compactable-range
                #:compact-surface-region
                #:assert-no-active-compaction
                #:basic-compaction-engine
                #:compaction-engine-summarize
                #:compaction-basic-error)
  (:import-from #:eikonal.harness.compaction.compaction
                #:compaction-engine
                #:compaction-engine-compact-if-needed
                #:compaction-engine-compact-region
                #:compaction-engine-compact-now
                #:+compaction-service-name+
                #:compaction-result-shadowed-seqs
                #:compaction-result-shadowed-range
                #:compaction-result-shadowed-token-count
                #:compaction-result-summary
                #:compact-checkpoint-source
                #:is-compact-checkpoint-source)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:listener-capability
                #:native-context-plugin)
  (:import-from #:eikonal.harness.core.session
                #:session-create
                #:session-append
                #:session-events
                #:session-at
                #:session-next-seq
                #:session-surface
                #:session-derive-event-message
                #:session-derive-messages
                #:session-request-header
                #:surface-manager-nodes
                #:surface-manager-replace-generation
                #:event-seq
                #:event-type
                #:event-data
                #:make-replace-surface-op)
  (:import-from #:eikonal.harness.core.agent
                #:agent
                #:agent-session
                #:agent-options)
  (:import-from #:eikonal.harness.llm.llm
                #:create-user-message
                #:create-assistant-message
                #:create-system-message
                #:create-message
                #:message-content
                #:message-role
                #:content-block-type
                #:llm-adapter
                #:adapter-resolve-model
                #:adapter-stream
                #:llm-register-adapter
                #:make-llm-error)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
