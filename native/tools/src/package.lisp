;;;; package.lisp --- package definition
;;;;
;;;; Native port of `packages/core/tools' (system EIKONAL.HARNESS.NATIVE.TOOLS).
;;;; Its files land batch by batch: the schema layer (JSON-SCHEMA, SCHEMA,
;;;; TS-TYPES, PY-TYPES) first, then the runtime (INDEX), the PTC bridge and the
;;;; registry it belongs to, and the fixture factory (TESTING).
;;;;
;;;; Most of what used to be a package prefix is imported rather than qualified,
;;;; because this layer sits on those seams rather than merely mentioning them: it
;;;; extends the harness error base, builds on the scope layer store, registers
;;;; against the prompt registry, and drives the four optional capability seams.
;;;; `CORDIS' stays qualified: the event bus is the host framework this module still
;;;; speaks, and it reads better spelled out at the few sites that use it than
;;;; imported wholesale.  The schema operators come from
;;;; EIKONAL.HARNESS.NATIVE.CONFIG.

(defpackage #:eikonal.harness.native.tools
  (:use #:cl)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.native.service
                #:define-service
                #:activate
                #:deactivate
                #:disposable-service-mixin
                #:service-add-disposers)
  (:import-from #:eikonal.harness.native.llm
                #:define-harness-error
                #:harness.error
                #:harness.error.code
                #:harness.error.message
                #:harness.error.cause
                #:create-user-message
                #:encode-message
                #:create-tool-result-message
                #:content-block-arguments
                #:content-block-id
                #:content-block-name
                #:content-block-type
                #:content-block-text)
  (:import-from #:eikonal.harness.util.values
                #:is-json-value
                #:assert-never
                #:snapshot-json-value
                #:deep-freeze)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p
                #:json-object-p
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:abort-signal-abort
                #:abort-signal-listen)
  (:import-from #:eikonal.harness.core.scope
                #:scope-of
                #:scope-target
                #:layer-empty-p
                #:make-named-entries
                #:named-entries-insert
                #:named-entries-entries
                #:named-entries-empty-p
                #:make-anonymous-entries
                #:anonymous-entries-append
                #:anonymous-entries-values
                #:anonymous-entries-empty-p
                #:make-scoped-layers
                #:scoped-layers-global
                #:scoped-layers-scoped
                #:scoped-layers-peek
                #:scoped-layers-chain-layers
                #:scoped-layers-effect)
  (:import-from #:eikonal.harness.native.system-prompt
                #:system-prompt-section
                #:system-prompt-tools
                #:system-prompt-get-section-order)
  (:import-from #:eikonal.harness.native.session
                #:event-seq
                #:make-message-envelope-event
                #:make-tool-call-event
                #:session-append
                #:session-header
                #:session-header-cwd
                #:tool-result-event)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-registry-require-initiator
                #:agent-session)
  (:import-from #:eikonal.harness.native.working-directory
                #:working-directory-service-ensure)
  (:import-from #:eikonal.harness.native.sandbox
                #:+escalation-targets+
                #:validate-escalation-args
                #:approve-escalation
                #:escalation-approver
                #:escalation-approver-request
                #:sandbox-outcome
                #:sandbox-outcome-p
                #:sandbox-outcome-mode
                #:sandbox-outcome-denied
                #:sandbox-outcome-enforcement
                #:sandbox-outcome-runner-failed
                #:sandbox-outcome-from-plist
                #:sandbox-outcome-to-plist)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:sandbox-policy-resolve)
  (:import-from #:eikonal.harness.native.ptc-runtime
                #:ptc-runtime-language
                #:ptc-runtime-program-format
                #:ptc-runtime-execution-instructions
                #:ptc-runtime-sandbox-mode
                #:ptc-runtime-timeout
                #:ptc-runtime-resolve
                #:ptc-runtime-run)
  (:import-from #:eikonal.harness.native.user-approval
                #:approval-required-p
                #:approval-service-effective-policy
                #:approval-service-turn-open-p
                #:approval-service-request)
  (:export
   ;; errors.lisp --- the refusals this module authors itself
   #:tools-error
   #:tools-error-code
   #:tool-result-not-lossless-error
   #:execution-arguments-not-lossless-error
   #:removed-tool-config-error
   #:removed-tool-config-error-field
   #:max-parallel-sub-calls-error
   #:sdk-renderer-missing-error
   #:sdk-renderer-missing-error-language
   #:ptc-runtime-missing-error
   #:ptc-runtime-missing-error-mode
   #:unsupported-runtime-language-error
   #:unsupported-runtime-language-error-table
   #:unsupported-runtime-language-error-language
   #:unsupported-runtime-language-error-known
   #:sandbox-policy-missing-error
   #:not-lossless-before-projection-error
   #:not-lossless-before-projection-error-name
   #:not-lossless-before-projection-error-subject
   #:not-lossless-before-projection-error-projection
   #:tool-when-not-callable-error
   #:tool-when-not-callable-error-name
   #:tool-activation-error
   #:tool-activation-error-name
   #:tool-executor-unavailable-error
   #:tool-batch-execution-error
   #:tool-batch-execution-error-cause
   #:tool-batch-execution-error-partial
   #:tool-output-declaration-error
   #:tool-output-declaration-error-name
   #:tool-timeout-not-finite-error
   #:tool-timeout-not-finite-error-name
   #:reserved-tool-name-error
   #:reserved-tool-name-error-name
   #:present-as-unscoped-error
   #:present-as-conflict-error
   #:present-as-conflict-error-mode
   #:present-as-conflict-error-existing
   #:restrict-unscoped-error
   #:restrict-empty-filter-error
   #:restrict-reserved-name-error
   #:restrict-reserved-name-error-name
   #:restrict-unknown-global-tools-error
   #:restrict-unknown-global-tools-error-unknown
   #:restrict-unknown-global-tools-error-known
   #:missing-cancellation-state-error
   #:unprepared-execution-error
   #:post-execute-replaces-both-error
   #:post-execute-replaces-failed-value-error
   #:tool-argument
   #:tool-argument-raw
   #:tool-argument-raws-not-lossless-error
   #:tool-arguments-not-detachable-error
   #:run-over-not-dispatched-error
   #:run-over-not-dispatched-error-reason
   #:run-over-not-dispatched-error-name
   #:run-over-result-discarded-error
   #:run-over-result-discarded-error-reason
   #:run-over-result-discarded-error-name
   #:description-invalid-error
   #:timeout-unsupported-error
   #:timeout-invalid-error
   #:sandbox-permissions-unsupported-error
   #:define-tool-timeout-error
   #:define-tool-timeout-error-name
   #:define-tool-retryable-error
   #:define-tool-retryable-error-name
   #:define-tool-retryable-error-value
   ;; json-schema.lisp --- the enforced raw JSON Schema subset
   #:json-schema-error
   #:json-schema-error-violations
   #:make-json-schema-error
   #:+unsupported-schema-code+
   #:is-json-schema-record
   #:is-plain-json-array
   #:assert-supported-json-schema
   #:assert-object-json-schema
   #:validate-json-schema-value
   ;; schema.lisp --- the author-facing schema DSL, and the definition builder
   #:value-schema-spec-to-json-schema
   #:parameter-schema-spec-to-json-schema
   #:tool-args-error
   #:tool-args-error-violations
   #:make-tool-args-error
   #:+invalid-args-code+
   #:validate-args
   #:define-tool
   #:tool
   #:tool-p
   #:tool-definition-plist
   ;; ts-types.lisp --- the TypeScript SDK projection
   #:json-schema-to-ts
   #:render-tools-sdk
   ;; py-types.lisp --- the Python SDK projection
   #:json-schema-to-py
   #:render-tools-sdk-py
   ;; recovery.lisp --- the restarts a failed call and a refused approval offer
   #:tool-call-failed
   #:tool-call-failed-cause
   #:tool-call-failed-exec
   #:tool-call-failed-attempt
   #:tool-approval-refused
   #:tool-approval-refused-outcome
   #:tool-approval-refused-tool-name
   #:tool-approval-refused-call-id
   #:tool-approval-refused-attempt
   #:tool-retry-exhausted-error
   #:tool-retry-exhausted-error-tool-name
   #:tool-retry-exhausted-error-attempts
   #:tool-recovery-aborted-error
   #:tool-recovery-unavailable-error
   #:tool-recovery-unavailable-error-restart
   #:*max-tool-retry-attempts*
   #:tool-runtime-max-retry-attempts
   #:tool-runtime-max-parallel-sub-calls
   #:tool-runtime-set-max-parallel-sub-calls
   #:*max-approval-retries*
   #:retry-tool-call
   #:recovery-policy
   #:fail-fast-policy
   #:retry-transient-policy
   #:interactive-policy
   #:decide-tool-recovery
   #:decide-approval-recovery
   #:decide-model-request-recovery
   #:decide-turn-budget-recovery
   #:transient-provider-failure-p
   #:transient-tool-failure-p
   #:call-with-tool-recovery
   #:with-tool-recovery
   #:with-turn-recovery
   #:continue-tool-call
   #:abort-tool-call
   #:request-approval
   #:retry-approval
   #:deny-approval
   ;; result.lisp --- the typed consumer-side view of one result
   #:tool-result
   #:tool-result-p
   #:tool-result-from-plist
   #:tool-result-to-plist
   #:tool-result-content
   #:tool-result-is-error-p
   #:tool-result-value
   #:make-tool-result
   #:execution
   #:execution-p
   #:execution-call-id
   #:execution-root-call-id
   #:execution-name
   #:execution-arguments
   #:execution-agent
   #:execution-signal
   #:execution-tool-set
   #:execution-parent
   #:execution-schema
   #:execution-token
   #:execution-retryable
   #:execution-safety
   #:execution-defer-context
   #:execution-conclude-turn
   #:execution-from-plist
   #:execution-to-plist
   #:tool-call
   #:tool-decision
   #:tool-decision-p
   #:tool-decision-kind
   #:tool-decision-reason
   #:tool-decision-info
   #:tool-decision-source
   #:tool-decision-ask
   #:tool-decision-from-plist
   #:tool-decision-to-plist
   #:tool-outcome
   #:tool-result-error
   #:make-tool-result
   #:execution
   #:execution-p
   #:execution-call-id
   #:execution-root-call-id
   #:execution-name
   #:execution-arguments
   #:execution-agent
   #:execution-signal
   #:execution-tool-set
   #:execution-parent
   #:execution-schema
   #:execution-token
   #:execution-retryable
   #:execution-safety
   #:execution-defer-context
   #:execution-conclude-turn
   #:execution-from-plist
   #:execution-to-plist
   #:tool-call
   #:tool-decision
   #:tool-decision-p
   #:tool-decision-kind
   #:tool-decision-reason
   #:tool-decision-info
   #:tool-decision-source
   #:tool-decision-ask
   #:tool-decision-from-plist
   #:tool-decision-to-plist
   #:tool-outcome
   #:tool-result-error-info
   #:tool-result-meta
   #:tool-result-meta-present-p
   #:tool-result-additional-contexts
   #:tool-result-additional-contexts-present-p
   #:tool-result-concludes-turn-p
   #:tool-stage
   #:make-tool-stage
   #:tool-stage-kind
   #:tool-stage-exec
   #:tool-stage-result
   ;; index.lisp --- the registry, its pipeline, and the PTC bridge
   #:tool-runtime-service
   #:make-tool-runtime-service
   #:tools-config
   #:make-tools-config
   #:tools-config-max-tool-retry-attempts
   #:make-tool-runtime-config
   #:tool-runtime-service-context
   #:tool-runtime-service-system-prompt
   #:tool-runtime-service-configuration
   #:tool-runtime-service-ptc-runtime
   #:tool-runtime-service-approval
   #:tool-runtime-service-sandbox-policy
   #:tool-runtime-service-working-directory
   #:tool-runtime-service-warn
   #:+tool-runtime-service-name+
   #:+run-code-name+
   #:+tool-presentation-modes+
   #:+ptc-sdk-languages+
   #:+tool-execution-modes+
   #:+tool-aborted+
   #:+tool-aborted-before-dispatch+
   #:+unknown-tool-code+
   #:+invalid-tool-output-code+
   #:+code-run-failed-code+
   #:tool-not-found-error
   #:make-tool-not-found-error
   #:tool-output-error
   #:tool-output-error-violations
   #:make-tool-output-error
   #:code-run-failed-error
   #:make-code-run-failed-error
   #:tool-runtime-scheduler
   #:tool-scheduler
   #:tool-scheduler-prepare
   #:tool-scheduler-dispatch
   #:tool-scheduler-finalize
   #:tool-scheduler-finish
   #:tool-runtime-execute
   #:tool-runtime-register
   #:tool-runtime-restrict
   #:tool-runtime-guard
   #:tool-runtime-get
   #:tool-runtime-executable
   #:tool-runtime-resolve
   #:resolved-tool-set
   #:resolved-tool-set-p
   #:resolved-tool-set-view
   #:resolved-tool-set-dispose
   #:tool-runtime-all-definitions
   #:tool-runtime-all-schemas
   #:tool-runtime-schemas
   #:tool-runtime-execution-mode
   #:tool-runtime-recovery-policy
   #:tool-runtime-present-as
   #:tool-value->json
   #:tool-aborted-result
   #:tool-aborted-before-dispatch-result
   #:render-value
   #:create-run-code-tool
   #:tool-runtime-transport-schema
   #:define-content-tool-fixture

   ;; dispatch-pool.lisp --- the workers a parallel group's bodies run on
   #:+default-max-parallel-tool-calls+
   #:dispatch-pool
   #:make-dispatch-pool
   #:dispatch-pool-timeout-seconds
   #:dispatch-pool-dispose
   #:dispatch-pool-receive
   #:dispatch-pool-try-receive
   #:dispatch-pool-open
   #:dispatch-pool-submit
   #:dispatch-pool-cancel-group
   #:dump-all-thread-backtraces
   #:*dispatch-timeout-seconds*
   #:*dump-thread-backtraces-on-timeout*

   ;; executor-protocol.lisp / executor.lisp --- who describes and runs a batch
   #:tool-executor
   #:tool-executor-p
   #:tool-executor-describe
   #:tool-executor-execute
   #:native-tool-executor
   #:make-native-tool-executor
   #:tool-executor-mode
   #:tool-runtime-executor
   #:tool-runtime-set-executor
   #:tool-runtime-clear-executor
   #:tool-executor-conflict-error
   #:tool-executor-conflict-error-existing

   ;; batch.lisp --- one assistant step's calls, scheduled
   #:execute-tool-batch
   #:tool-name
   #:tool-safety
   #:uncommitted-tool-calls-error
   #:dispatch-timeout-error
   #:dispatch-timeout-error-call-ids
   #:dispatch-timeout-error-seconds))
