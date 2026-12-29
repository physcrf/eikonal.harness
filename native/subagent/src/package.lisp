;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose root
;;;; re-exports `types.ts', `descriptor.ts', `projection.ts', `catalog.ts', and
;;;; `control.ts' beside its own seam, and whose `client.ts' only re-exports the
;;;; control and descriptor wire types.  A Common Lisp package has no subpath
;;;; exports, so everything the module publishes is exported from here.
;;;;
;;;; Neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.NATIVE.AGENT imports what it reads: `use' would also adopt the
;;;; whole of the host package and of every neighbour.
;;;;
;;;; `HOST' stays qualified: what the files that use it reach for is the
;;;; framework itself, which reads better spelled out at the few sites than
;;;; imported wholesale.

(defpackage #:eikonal.harness.native.subagent
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.session
                #:session-log-offset
                #:session
                #:session-id
                #:session-header
                #:session-header-id
                #:session-header-version
                #:session-header-cwd
                #:session-header-created-at
                #:session-header-delegation-depth
                #:session-header-origin
                #:session-header-parent-session
                #:session-header-agent-preset
                #:session-header-is-seeded-p
                #:session-append
                #:session-is-own-seq
                #:session-request-header
                #:session-events
                #:session-own-events
                #:session-next-seq
                #:session-first-live-seq
                #:session-inherited-event-count
                #:session-store-get
                #:session-store-flush
                #:+sessions-service-name+
                #:event-type
                #:event-seq
                #:event-time
                #:event-data
                #:turn-end-event-reason
                #:event-message
                #:message-event-stream
                #:+empty-object+)
  (:import-from #:eikonal.harness.native.agent-preset-integration
                #:agent-presets-composed-preset
                #:agent-presets-compose-from
                #:agent-presets-mount)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-session
                #:agent-options
                #:agent-inbox
                #:agent-status
                #:agent-ctx
                #:agent-followup
                #:agent-steer
                #:agent-send
                #:agent-inject
                #:agent-when-idle
                #:agent-cancel
                #:agent-run-maintenance
                #:agent-options-provider
                #:agent-options-model
                #:agent-options-reasoning-effort
                #:agent-options-max-tokens
                #:inbox-next-turn
                #:inbox-next-step
                #:consumed-work
                #:consumed-work-end
                #:consumed-work-dropped-unrun
                #:fold-consumed-work
                #:agent-registry-get
                #:agent-registry-create
                #:agent-registry-resume
                #:agent-factory-create-agent
                #:agent-registry
                #:unimplemented-operation-error
                #:unimplemented-operation-error-object-class
                #:unimplemented-operation-error-operation)
  (:import-from #:eikonal.harness.native.agent-loop
                #:ensure-agent-runner
                #:agent-register-turn-options
                #:*turn-max-steps*
                #:*turn-max-wall-ms*
                #:*turn-max-tokens*
                #:*turn-max-cost*
                #:*turn-prices*)
  (:import-from #:eikonal.harness.native.llm
                #:content-block-type
                #:content-block-text
                #:content-has-image
                #:join-assistant-stream-text
                #:bound-context-summary
                #:create-user-message
                #:create-assistant-message
                #:llm-resolve-model-info
                #:message-id
                #:message-role
                #:message-content
                #:message-source
                #:message-source-kind
                #:harness.error
                #:define-harness-error
                ;; The two readers the family's own names forward to, so a
                ;; SUBAGENT-ERROR is routable wherever a HARNESS.ERROR is.
                #:harness.error.message
                #:harness.error.code)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:tool-runtime-get
                #:tool-runtime-restrict
                #:tool-runtime-register
                #:tool-runtime-guard
                #:validate-json-schema-value
                #:tool-args-error
                #:assert-object-json-schema)
  (:import-from #:eikonal.harness.core.scope
                #:scope-target)
  (:import-from #:eikonal.harness.native.session-persistence
                #:+session-persistence-service-name+
                #:session-persistence-stat)
  (:import-from #:eikonal.harness.native.jobs
                #:+job-outcome-statuses+
                #:make-job-completion
                #:job-completion-settle
                #:job-completion-fail
                #:job-completion-listen
                #:job-completion-await
                #:job-completion-p)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:projection-definition-key
                #:projection-definition-init
                #:projection-definition-apply
                #:projection-definition-wire-view
                #:projection-definition-state-version
                #:projection-handle-dispose
                #:session-projection-registry-register
                #:session-projection-registry-snapshot
                #:session-projection-registry-cached-snapshot
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value
                #:assert-never
                #:is-json-value)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-p
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.util.chunked-list
                #:+chunk-capacity+
                #:append-chunked-list
                #:iterate-chunked-list
                #:chunked-list-values)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:import-from #:eikonal.harness.native.working-directory
                #:+working-directory-service-name+
                #:working-directory-service-ensure)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p
                #:normalize-path)
  (:import-from #:alexandria
                #:remove-from-plist)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-listen
                #:abort-signal
                #:abort-signal-p
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:abort-signal-abort)
  (:import-from #:eikonal.harness.native.config
                #:defconfig
                #:schema-any
                #:schema-array
                #:schema-const
                #:schema-default
                #:schema-lazy
                #:schema-max
                #:schema-min
                #:schema-natural
                #:schema-number
                #:schema-object
                #:schema-required
                #:schema-string
                #:schema-step
                #:schema-union
                #:schema-validate
                #:validation-error)
  (:import-from #:eikonal.harness.native.settings
                #:settings
                #:settings-install-section)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-section
                #:system-prompt-context
                #:system-prompt-get-section-order
                #:system-prompt-get-context-order)
  (:export
   ;; the shared capacity slots (continuation-activation.lisp) and the one-shot
   ;; driver this system now owns (activation.lisp)
   #:activation-pool-count
   #:activation-pool-reserve
   #:make-activation-pool
   #:resolve-subagent-directory
   #:parent-working-directory
   #:child-directory
   #:start-in-process-run
   #:to-stop-reason
   #:read-result
   ;; the child-scoped structured-output contract
   #:+structured-output-tool+
   #:+structured-output-instruction+
   #:structured-attachment
   #:structured-attachment-captured
   #:structured-attachment-accepts-input
   #:attach-structured-runtime)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy-override-of)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-service-name+)
  (:import-from #:eikonal.harness.native.permission-presets
                ;; The roster's service name, and the class this port's roster
                ;; seam forwards to.  A symbol of this package's own spelling
                ;; would never reach the registration.
                #:+permission-presets-service-name+
                #:permission-preset-service
                #:permission-preset-service-current)
  (:import-from #:eikonal.harness.native.session-projection-cache
                ;; Likewise for the durable projection cache.  Its READER is not
                ;; imported: this package's own seam generic carries that name,
                ;; so the forwarding method below spells it in full.  The NAME is
                ;; the host key the cache is provided under, which the native
                ;; row maps from its service keyword.
                #:+session-projection-cache-service-name+
                #:session-projection-cache-service)
  (:import-from #:eikonal.harness.native.attachment
                #:+attachments-service-name+
                #:is-attachment-error
                #:attachment-error-code
                #:attachment-error-message
                #:attachment-store-admit-prompt-content)
  (:export
   ;; the service name
   #:+subagents-service-name+

   ;; types.ts: the run identity and the closed stop-reason vocabulary
   #:subagent-run-id
   #:+subagent-stop-reasons+
   #:subagent-stop-reason-p

   ;; types.ts: one terminal result
   #:make-subagent-result
   #:subagent-result-output
   #:subagent-result-structured-p
   #:subagent-result-structured
   #:subagent-result-diagnostic-p
   #:subagent-result-diagnostic
   #:subagent-result-stop-reason

   ;; types.ts: one published run handle
   #:make-subagent-run
   #:subagent-run-run-id
   #:subagent-run-local-agent
   #:subagent-run-result
   #:subagent-run-dispose
   #:subagent-run-p

   ;; types.ts: one provider and its start-time capabilities
   #:make-subagent-provider
   #:subagent-provider-p
   #:subagent-provider-name
   #:subagent-provider-capabilities
   #:subagent-provider-inherits-parent-context-p
   #:subagent-provider-agent-route-defaults
   #:subagent-provider-start
   #:subagent-provider-prepare-continuable
   #:make-subagent-capabilities
   #:subagent-capabilities-p
   #:subagent-capabilities-agent-options-p
   #:subagent-capabilities-agent-preset-p
   #:subagent-capabilities-output-schema-p
   #:subagent-capabilities-depth-limit-p
   #:subagent-capabilities-tool-filter-p
   #:subagent-capabilities-persona-p

   ;; types.ts: the observed lifecycle payloads
   #:subagent-run-info-run-id
   #:subagent-run-info-provider
   #:subagent-run-info-id
   #:subagent-run-info-local-p
   #:subagent-run-end-info-run-id
   #:subagent-run-end-info-provider
   #:subagent-run-end-info-id
   #:subagent-run-end-info-local-p
   #:subagent-run-end-info-stop-reason
   #:subagent-run-end-info-last-assistant-message

   ;; depth.ts
   #:delegation-depth-of
   #:assert-subagent-max-depth

   ;; assistant-output.ts
   #:assistant-output-fold
   #:make-assistant-output-fold
   #:assistant-output-fold-p
   #:assistant-output-fold-push
   #:assistant-output-fold-push-text
   #:assistant-output-fold-collect
   #:final-assistant-output

   ;; inbox.ts
   #:+subagent-deliveries+
   #:subagent-delivery-p
   #:subagent-inbox
   #:make-subagent-inbox
   #:subagent-inbox-p
   #:subagent-inbox-agent
   #:subagent-inbox-closing
   #:subagent-inbox-has-pending-p
   #:subagent-inbox-deliver
   #:subagent-inbox-close

   ;; internal.ts
   #:mark-adjacent-agent-send-message-tool
   #:is-adjacent-agent-send-message-tool
   #:subagent-runtime-deliver-prompt
   #:queue-host-subagent-prompt
   #:steer-host-subagent-prompt

   ;; run-settlement.ts
   #:settle-run

   ;; descriptor.ts
   #:+subagent-descriptor-version+
   #:snapshot-subagent-descriptor
   #:fold-subagent-descriptor
   #:running-subagent-descendants
   #:subagent-activity-items
   #:parse-subagent-descriptor
   #:parse-tool-filter
   #:subagent-descriptor-mode
   #:subagent-descriptor-provider
   #:subagent-descriptor-label-p
   #:subagent-descriptor-label
   #:subagent-descriptor-agent-provider
   #:subagent-descriptor-agent-model
   #:subagent-descriptor-agent-reasoning-effort
   #:subagent-descriptor-persona
   #:subagent-descriptor-agent-preset
   #:subagent-descriptor-tool-filter

   ;; projection-types.ts: the closed row vocabularies
   #:+subagent-entry-modes+
   #:subagent-entry-mode-p

   ;; projection.ts
   #:+subagent-timing-state-version+
   #:+subagent-identity-state-version+
   #:subagent-timing-projection-definition
   #:subagent-identity-projection-definition
   #:make-timing-state
   #:timing-state-settled-ms
   #:timing-state-active
   #:timing-state-pending-turn-start
   #:timing-state-descriptor-seen-p
   #:make-identity-state
   #:identity-state-identity
   #:descriptor-identity

   ;; catalog.ts
   #:+subagent-catalog-version+
   #:subagent-catalog-projection-definition
   #:establish-catalog-child

   ;; control-types.ts: the client-safe control vocabulary.  The activity union
   ;; and the wire failure codes are exported because the original exports their
   ;; type-level counterparts, which a consumer routes on; the `gateway/*' codes
   ;; stay internal, because that vocabulary belongs to the Remote gateway
   ;; protocol rather than to this module, and this port hosts it only where its
   ;; own refusals are built.
   #:+subagent-list-entry-kinds+
   #:+subagent-list-entry-reasons+
   #:+subagent-list-entry-activities+
   #:+subagent-control-error-codes+

   ;; control.ts
   #:validate-control-request
   #:catalog-view
   #:reject-catalog-read
   #:reject-prompt

   ;; lifecycle.ts
   #:make-lifecycle-emitter
   #:lifecycle-emitter-p
   #:lifecycle-emitter-emit
   #:create-lifecycle-emitter
   #:create-activation-observer
   #:observe-run
   #:epoch-stop-reason
   #:render-thrown

   ;; child-agent.ts
   #:+subagent-delegation-context+
   #:make-child-composition
   #:child-composition-p
   #:child-composition-persona
   #:child-composition-tool-filter
   #:child-composition-agent-preset
   #:resolve-child-depth
   #:parent-agent-options-for-delegation
   #:resolve-child-agent-options
   #:agent-presets-composed-preset
   #:agent-presets-compose-from
   #:agent-presets-mount
   #:child-session-meta
   #:apply-child-composition
   #:note-explicit-preset
   #:make-delegated-policy-overrides
   #:delegated-policy-overrides-p
   #:delegated-policy-overrides-permission-preset
   #:delegated-policy-overrides-sandbox-mode
   #:delegated-policy-overrides-approval-policy
   #:capture-delegated-policy-overrides
   #:append-delegated-policy-overrides

   ;; continuation-messages.ts
   #:+agent-message-source-kind+
   #:+subagent-settled-message-source-kind+
   #:make-agent-message-source
   #:agent-message-source-sender
   #:create-agent-message
   #:with-continuable-return-guidance
   #:settlement-summary
   #:create-settlement-message

   ;; out-of-process.ts
   #:+max-subagent-diagnostic-bytes+
   #:limit-subagent-diagnostic
   #:no-start-capabilities
   #:assert-positive-finite
   #:assert-usable-cwd
   #:validate-configured-cwd
   #:resolve-child-cwd
   #:settle-run-result
   #:subprocess-run-handle

   ;; list-children.ts
   #:+cold-read-concurrency+
   #:list-children
   #:list-descendants

   ;; list-children.ts: the peer services this port does not carry
   #:+session-query-service-name+
   #:+session-projection-cache-service-name+
   #:session-query-list-sessions
   #:session-query-observe-session
   #:session-query-error-code
   #:session-projection-cache-cached-snapshot

   ;; continuation.ts
   #:subagent-continuation-manager
   #:make-subagent-continuation-manager
   #:subagent-continuation-manager-p
   #:dispose-subagent-continuation-manager
   #:dispose-continuable-activation-registry
   #:subagent-continuation-start-continuable
   #:subagent-continuation-send-message
   #:subagent-continuation-queue-prompt
   #:subagent-continuation-steer-prompt
   #:subagent-continuation-interrupt
   #:subagent-continuation-drain
   #:subagent-continuation-drain-descendants
   #:subagent-continuation-drain-children
   #:subagent-continuation-send-to-parent
   #:subagent-continuation-cold-resume

   ;; services.lisp: the collaborators a composition supplies
   #:subagent-services
   #:make-subagent-services
   #:subagent-services-settings
   #:subagent-services-agents
   #:subagent-services-sessions
   #:subagent-services-tool-runtime
   #:subagent-services-system-prompt
   #:subagent-services-agent-presets
   #:subagent-services-permission-presets
   #:subagent-services-sandbox-policy
   #:subagent-services-approval
   #:subagent-services-attachments
   #:subagent-services-working-directory
   #:subagent-services-persistence
   #:subagent-services-session-query
   #:subagent-services-projection-cache
   #:subagent-services-projections
   #:subagent-services-llm
   #:subagent-services-jobs

   ;; index.ts: the service
   #:subagent-runtime
   #:make-subagent-runtime
   #:subagent-runtime-configuration
   #:subagent-runtime-context
   #:subagent-runtime-services
   #:subagent-runtime-settings
   #:subagent-runtime-agents
   #:subagent-runtime-projections
   #:subagent-config
   #:subagent-config-max-depth
   #:subagent-config-max-active-subagents
   #:make-subagent-config
   #:subagent-runtime-config
   #:subagent-runtime-max-depth
   #:subagent-runtime-max-active-subagents
   #:subagent-runtime-resolve-max-depth
   #:subagent-runtime-register-provider
   #:subagent-runtime-get-provider
   #:subagent-runtime-list
   #:subagent-runtime-start
   #:subagent-runtime-start-continuable
   #:subagent-runtime-send-message
   #:subagent-runtime-interrupt
   #:subagent-runtime-drain-continuable-descendants
   #:subagent-runtime-drain-continuable-children
   #:subagent-runtime-list-children
   #:subagent-runtime-list-descendants
   #:subagent-runtime-remote-export-list
   #:subagent-runtime-prompt
   #:subagent-runtime-interrupt-by-parent

   ;; failures this module authors itself
   #:subagent-error
   #:subagent-error-code
   #:subagent-error-message
   #:activation-closing-error
   #:activation-limit-reached-error
   #:duplicate-child-error
   #:unauthorized-error
   #:draining-error
   #:activation-teardown-failed-error
   #:parent-unavailable-error
   #:not-resumable-error
   #:model-does-not-support-images-error
   #:persistence-unavailable-error
   #:continuation-unavailable-error
   #:duplicate-provider-error
   #:unsupported-capability-error
   #:unsupported-capability-error-capability
   #:no-provider-error
   #:no-provider-error-name
   #:subagent-cancelled-error
   #:projections-unavailable-error
   #:session-store-unavailable-error
   #:query-unavailable-error
   #:subagent-depth-error
   #:subagent-depth-error-attempted-depth
   #:subagent-depth-error-max-depth
   #:depth-shape-error
   #:depth-shape-error-message
   #:descriptor-error
   #:descriptor-error-message
   #:out-of-process-error
   #:out-of-process-error-message
   #:control-request-error
   #:control-request-error-method
   #:control-request-error-issues
   #:control-refusal-error
   #:control-refusal-error-code
   #:control-refusal-error-message
   #:control-refusal-error-details
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation)
  (:import-from #:eikonal.harness.native.tools
                #:execution-conclude-turn
                #:execution-from-plist
                #:execution-name
                #:execution-parent
                #:execution-token))
