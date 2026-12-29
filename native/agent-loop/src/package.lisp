;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with a
;;;; subpath outlet for its invariant companion (`./invariant', recorded as not
;;;; ported).  Everything the module publishes is exported, plus the internals the
;;;; test suite drives by name, the way EIKONAL.HARNESS.NATIVE.TOOLS exports its own layers.
;;;;
;;;; HOST stays qualified: what this file reaches for is the framework, and the
;;;; few names below are the neighbour vocabularies the driver reads — the message
;;;; model, the session log's surface readers, the projection seam, and the agent
;;;; contract this module implements.

(defpackage #:eikonal.harness.native.agent-loop
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.native.llm
                #:content-block-arguments
                #:content-block-id
                #:content-block-name
                #:content-block-type
                #:content-block-text
                #:encode-message
                #:decode-tool-call-block
                #:make-assistant-message
                #:create-system-message
                #:create-tool-result-message
                #:create-user-message
                #:error-chain
                #:harness.error
                #:harness.error.code
                #:llm-error
                #:llm-error-failure
                #:llm-prepare-call
                #:llm-stream
                #:make-llm-error
                #:mark-agent-loop-request
                #:message-content
                #:message-id
                #:message-source
                #:message-source-kind
                #:message-source-plugin)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:canonical-header
                #:decode-event
                #:event-data
                #:event-seq
                #:event-source-event-seqs
                #:event-type
                #:handle-event
                #:header-equals
                #:inbox-spliced-event-inserted
                #:interrupted-turn-closers
                #:close-unanswered-tool-calls
                #:is-replacement-surface-event
                #:assistant-message-event
                #:make-message-envelope-event
                #:make-replace-surface-op
                #:make-user-message-event
                #:event-message
                #:make-session-preparation
                #:session-append
                #:session-at
                #:session-derive-messages
                #:session-tool-history
                #:session-events
                #:session-header
                #:session-header-cwd
                #:session-id
                #:session-inherited-event-count
                #:session-preparation
                #:session-preparation-dispose
                #:session-preparation-session
                #:session-request-context
                #:session-request-header
                #:session-store-announce
                #:session-store-enter
                #:session-store-prepare
                #:session-surface
                #:system-message-event
                #:surface-manager-content-generation
                #:surface-manager-nodes)
  (:import-from #:eikonal.harness.native.session-persistence
                #:+session-persistence-service-name+
                #:session-handle-append
                #:session-handle-close
                #:session-handle-header
                #:session-handle-inherited-event-count
                #:session-handle-read
                #:session-persistence-create
                #:session-persistence-not-found-error
                #:session-persistence-open)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry-register
                #:session-projection-registry-state-of
                #:projection-handle-state-of
                #:projection-handle-dispose)
  (:import-from #:eikonal.harness.native.tools
                #:+default-max-parallel-tool-calls+
                #:+tool-runtime-service-name+
                #:dispatch-pool
                #:dispatch-pool-dispose
                #:dispatch-pool-receive
                #:dispatch-pool-timeout-seconds
                #:dispatch-pool-try-receive
                #:dump-all-thread-backtraces
                #:dispatch-timeout-error
                #:dispatch-timeout-error-call-ids
                #:dispatch-timeout-error-seconds
                #:execute-tool-batch
                #:make-dispatch-pool
                #:resolved-tool-set-dispose
                #:tool-activation-error
                #:tool-runtime-resolve
                #:tool-executor-execute
                #:tool-executor-unavailable-error
                #:tool-runtime-executor
                #:uncommitted-tool-calls-error
                #:*dispatch-timeout-seconds*
                #:*dump-thread-backtraces-on-timeout*
                #:tool-result
                #:tool-result-from-plist
                #:tool-result-content
                #:tool-result-is-error-p
                #:tool-result-error-info
                #:tool-result-meta
                #:tool-result-meta-present-p
                #:tool-result-additional-contexts
                #:tool-result-concludes-turn-p
                #:tool-stage-kind
                #:tool-stage-exec
                #:tool-stage-result)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose
                #:scope-raw-dispose)
  (:import-from #:eikonal.harness.native.config
                #:defconfig
                #:schema-any
                #:schema-array
                #:schema-default
                #:schema-max
                #:schema-min
                #:schema-number
                #:schema-object
                #:schema-required
                #:schema-step
                #:schema-string
                #:schema-validate
                #:validation-error)
  (:import-from #:eikonal.harness.native.settings
                #:settings
                #:settings-install-section)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:join-context-sections
                #:render-context-sections
                #:render-prompt
                #:system-prompt-assemble
                #:system-prompt-variable)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid
                #:sha256-hex)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-listen
                #:abort-signal-reason
                #:fuse-abort-signals
                #:make-abort-signal)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-registry-turn-boundary-of
                #:agent-cancel
                #:agent-ctx
                #:agent-dispatch-emit
                #:agent-dispatch-serial
                #:agent-dispatch-waterfall
                #:agent-events
                #:agent-factory-create-agent
                #:agent-factory-resume
                #:agent-followup
                #:agent-id
                #:agent-inbox
                #:agent-inject
                #:agent-options
                #:agent-options-max-tokens
                #:agent-options-model
                #:agent-options-provider
                #:agent-options-reasoning-effort
                #:agent-registry-announce
                #:agent-registry-enter
                #:agent-registry-set-factory
                #:agent-registry-with-initiator
                #:agent-run-maintenance
                #:make-agent-options
                #:agent-send
                #:agent-session
                #:agent-status
                #:agent-steer
                #:agent-when-idle
                #:assemble-context-for
                #:inbox
                #:inbox-append
                #:inbox-clear
                #:inbox-next-step
                #:inbox-next-turn
                #:inbox-prepend
                #:inbox-remove
                #:inbox-replace
                #:inbox-splice)
  (:export
   ;; constants.lisp --- the scheduler default
   #:+default-max-parallel-tool-calls+

   ;; agent.lisp --- the embedding caller's turn budget
   #:*turn-max-steps*
   #:agent-register-turn-options
   #:agent-turn-options
   #:agent-clear-turn-options
   #:*turn-max-wall-ms*
   #:*turn-max-tokens*
   #:*turn-max-cost*
   #:*turn-prices*
   #:turn-usage-cost

   ;; errors.lisp --- the refusals the loop signals on its own behalf
   #:agent-loop-error
   #:agent-loop-error-code
   #:inactive-agent-loop-error
   #:agent-busy-error
   #:agent-busy-error-id
   #:agent-phase-error
   #:agent-phase-error-id
   #:agent-phase-error-site
   #:missing-agent-driver-error
   #:missing-agent-driver-error-id
   #:unconfigured-persistence-error
   #:missing-agent-route-error
   #:missing-agent-route-error-id
   #:invalid-tool-call-cap-error
   #:invalid-tool-call-cap-error-value
   #:invalid-max-tokens-error
   #:invalid-max-tokens-error-value
   #:conflicting-agent-identity-error
   #:conflicting-agent-identity-error-id
   #:duplicate-agent-identity-error
   #:duplicate-agent-identity-error-first
   #:duplicate-agent-identity-error-id
   #:duplicate-agent-identity-error-identity
   #:stream-settlement-error
   #:agent-failure-contained
   #:agent-failure-contained-turn
   #:agent-failure-contained-step
   #:agent-failure-contained-boundary
   #:agent-failure-contained-failure
   #:turn-budget-exhausted
   #:turn-budget-exhausted-agent
   #:turn-budget-exhausted-turn
   #:turn-budget-exhausted-reason
   #:continue-turn
   #:stream-settlement-error-failure
   #:stream-settlement-error-settlement
   #:duplicate-pending-message-error
   #:duplicate-pending-message-error-id
   #:invalid-inbox-splice-error
   #:invalid-persisted-splice-error
   #:invalid-persisted-splice-error-seq
   #:invalid-persisted-splice-error-cause
   #:inactive-inbox-error
   #:inactive-inbox-error-session-id
   #:uncommitted-tool-calls-error
   #:dispatch-timeout-error
   #:dispatch-timeout-error-call-ids
   #:dispatch-timeout-error-seconds

   ;; index.lisp --- the concrete plugin, its factory, and its projections
   #:+agent-loop-service-name+
   #:+agent-loop-settings-namespace+
   #:+configured-agent-identities-key+
   #:agent-loop-service
   #:make-agent-loop-service
   #:agent-loop-service-context
   #:agent-loop-service-configuration
   #:agent-loop-service-agents
   #:agent-loop-service-sessions
   #:agent-loop-service-tool-runtime
   #:agent-loop-service-system-prompt
   #:agent-loop-service-projections
   #:agent-loop-service-settings
   #:agent-loop-service-persistence
   #:agent-loop-config
   #:agent-loop-settings
   #:agent-loop-settings-max-parallel-tool-calls
   #:agent-loop-settings-dispatch-timeout-seconds
   #:agent-loop-settings-agents
   #:make-agent-loop-settings
   #:agent-loop-create

   ;; runtime-context.lisp --- the two loop-owned surface messages
   #:system-prompt-commit
   #:system-prompt-commit-message
   #:system-prompt-commit-surface-op
   #:system-prompt-commit-source-event-seqs
   #:system-prompt-decision-input
   #:system-prompt-decision-input-in-history
   #:system-prompt-decision-input-starts-series
   #:make-system-prompt-decision-input
   #:make-system-prompt-projection
   #:system-prompt-projection
   #:system-prompt-projection-project
   #:make-runtime-context-projection
   #:runtime-context-projection
   #:runtime-context-projection-project

   ;; inbox.lisp --- the durable pending-work projection and facade
   #:+inbox-projection-definition+
   #:make-react-loop-inbox
   #:react-loop-inbox
   #:inbox-current
   #:inbox-claim
   #:inbox-has-pending-p

   ;; assistant-stream.lisp --- one attempt's framing and accumulation
   #:make-assistant-stream-attempt
   #:assistant-stream-attempt
   #:attempt-id
   #:attempt-turn
   #:attempt-step
   #:attempt-ended-p
   #:attempt-start
   #:attempt-push
   #:attempt-settle
   #:attempt-abandon
   #:attempt-stream
   #:attempt-blocks
   #:attempt-interrupted-blocks
   #:attempt-usage
   #:attempt-finish
   #:attempt-replay-state

   ;; dispatch-pool.lisp --- the workers a parallel tool group runs on
   #:make-dispatch-pool
   #:dispatch-pool-timeout-seconds
   #:dispatch-pool-dispose
   #:*dispatch-timeout-seconds*
   #:*dump-thread-backtraces-on-timeout*
   #:dispatch-pool-receive
   #:dispatch-pool-try-receive
   #:dump-all-thread-backtraces

   ;; tool-calls.lisp --- one assistant step's scheduler
   #:execute-tool-calls

   ;; runner.lisp --- the agent thread and its command mailbox
   #:agent-ticket
   #:agent-ticket-p
   #:agent-ticket-done-p
   #:agent-ticket-wait
   #:agent-runner
   #:agent-runner-p
   #:agent-runner-agent
   #:agent-runner-thread
   #:agent-runner-state
   #:find-agent-runner
   #:ensure-agent-runner
   #:agent-runner-stop
   #:stop-agent-runner
   #:agent-runner-call
   #:agent-runner-steer
   #:agent-runner-inject
   #:agent-runner-cancel
   #:agent-pump-commands

   ;; agent.lisp --- the default driver over queued turns and boundaries
   #:make-react-loop-agent
   #:react-loop-agent))
