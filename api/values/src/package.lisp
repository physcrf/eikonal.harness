;;;; package.lisp --- the value-accessor package

(defpackage #:eikonal.harness.api.values
  (:use #:cl)
  (:import-from #:eikonal.harness.native.user-questions #:user-question-error)
  (:import-from #:eikonal.harness.native.user-questions
                #:user-questions/request)
  (:import-from #:eikonal.harness.native.tools #:tool-approval-refused
                #:tool-approval-refused-outcome)
  (:import-from #:eikonal.harness.native.plan-mode #:plan-mode-error)
  (:import-from #:eikonal.harness.native.goal #:goal-error)
  (:import-from #:eikonal.harness.native.agent #:+agents-service-name+)
  (:import-from #:eikonal.harness.native.agent-loop
                #:+agent-loop-service-name+)
  (:import-from #:eikonal.harness.native.agent-preset-registry
                #:+agent-presets-service-name+)
  (:import-from #:eikonal.harness.native.attachment
                #:+attachments-service-name+)
  (:import-from #:eikonal.harness.native.agent-loop
                #:turn-budget-exhausted
                #:turn-budget-exhausted-agent
                #:turn-budget-exhausted-turn
                #:turn-budget-exhausted-reason
                #:continue-turn)
  (:import-from #:eikonal.harness.native.compaction
                #:+compaction-service-name+
                #:manual-compaction-error
                #:manual-compaction-error-code
                #:manual-compaction-error-message)
  (:import-from #:eikonal.harness.native.goal #:+goal-service-name+)
  (:import-from #:eikonal.harness.native.jobs #:+jobs-service-name+)
  (:import-from #:eikonal.harness.native.llm
                #:llm
                #:provider-request-failed
                #:provider-request-failed-provider
                #:provider-request-failed-model
                #:provider-request-failed-failure
                #:provider-request-failed-cause
                #:provider-request-failed-attempt
                #:retry-model-request
                #:use-fallback-chunks)
  (:import-from #:eikonal.harness.native.llm-deepseek #:+default-models+)
  (:import-from #:eikonal.harness.native.permission-presets
                #:+permission-presets-service-name+)
  (:import-from #:eikonal.harness.native.plan-mode #:+plan-mode-service-name+)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-policy-service-name+)
  (:import-from #:eikonal.harness.native.session #:+sessions-service-name+)
  (:import-from #:eikonal.harness.native.session
                #:make-recovery-decision-event
                #:recovery-decision-event-kind
                #:recovery-decision-event-decision
                #:recovery-decision-event-turn
                #:recovery-decision-event-attempt
                #:recovery-decision-event-detail)
  (:import-from #:eikonal.harness.native.session-persistence
                #:+session-persistence-service-name+
                #:session-already-owned-error)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+)
  (:import-from #:eikonal.harness.native.session-projection-cache
                #:+session-projection-cache-service-name+)
  (:import-from #:eikonal.harness.native.settings #:settings)
  (:import-from #:eikonal.harness.native.subagent #:+subagents-service-name+)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+persona-prefix-section+ #:+system-prompt-service-name+)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:recovery-policy
                #:fail-fast-policy
                #:retry-transient-policy
                #:interactive-policy
                #:decide-tool-recovery
                #:decide-approval-recovery
                #:decide-model-request-recovery
                #:decide-turn-budget-recovery)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-service-name+ #:approval/request)
  (:import-from #:eikonal.harness.native.workflow
                #:+workflow-engine-service-name+)
  (:import-from #:eikonal.harness.native.working-directory
                #:+working-directory-service-name+)
  (:export
   #:agent-ctx #:agent-session
   #:event-type #:event-data #:event-time #:session-events
   #:context-get #:context-root
   #:execution-agent #:execution-name #:execution-arguments #:execution-call-id
   #:session-id #:session-derive-messages #:session-header
   #:session-header-agent-preset #:session-append
   #:host-tree-p #:context-fiber #:fiber-parent
   #:system-prompt-section #:system-prompt-get-section-order #:system-prompt-assemble
   #:tool-runtime-resolve #:tool-runtime-restrict #:tool-set-definitions
   #:goal-service-get #:goal-service-create #:goal-service-clear
   #:goal-service-pause #:goal-service-resume #:goal-service-edit
   #:permission-preset-service-current #:permission-preset-service-set
   #:plan-mode-controller-get #:plan-mode-controller-set
   #:context-service
   #:execution-signal
   #:user-question-error #:tool-approval-refused #:tool-approval-refused-outcome
   #:user-questions/request #:approval/request
   #:provider-request-failed #:provider-request-failed-provider
   #:provider-request-failed-model #:provider-request-failed-failure
   #:provider-request-failed-cause #:provider-request-failed-attempt
   #:retry-model-request #:use-fallback-chunks
   #:turn-budget-exhausted #:turn-budget-exhausted-agent
   #:turn-budget-exhausted-turn #:turn-budget-exhausted-reason
   #:continue-turn
   #:recovery-policy #:fail-fast-policy #:retry-transient-policy
   #:interactive-policy #:decide-tool-recovery #:decide-approval-recovery
   #:decide-model-request-recovery #:decide-turn-budget-recovery
   #:make-recovery-decision-event #:recovery-decision-event-kind
   #:recovery-decision-event-decision #:recovery-decision-event-turn
   #:recovery-decision-event-attempt #:recovery-decision-event-detail
   #:plan-mode-error #:goal-error
   #:manual-compaction-error #:manual-compaction-error-code
   #:manual-compaction-error-message #:session-already-owned-error
   #:compaction-engine-compact-now #:compaction-result-shadowed-seqs
   #:compaction-result-shadowed-token-count
   #:agent-cancel #:agent-id #:agent-when-idle
   #:agent-preset-registry-generation-for #:generation-mount #:preset-mount-tree
   #:entry-options #:entry-service #:tree-entries #:tree-host
   #:content-block-id #:last-assistant-stream-chunk
   #:catalog-model-id #:catalog-model-name
   #:sandbox-policy-resolve
   #:session-projection-registry-state-of
   #:subagent-runtime-start
   #:derive-turn-token-usage
   #:retry-approval
   #:settle-foreground-run
   #:+agents-service-name+ #:+agent-presets-service-name+ #:+goal-service-name+
   #:+default-models+ #:+permission-presets-service-name+
   #:+plan-mode-service-name+ #:+sandbox-policy-service-name+
   #:+session-projections-service-name+ #:+subagents-service-name+
   #:+persona-prefix-section+ #:+system-prompt-service-name+
   #:+tool-runtime-service-name+ #:+workflow-engine-service-name+
   #:+agent-loop-service-name+ #:+attachments-service-name+
   #:+compaction-service-name+ #:+jobs-service-name+ #:llm
   #:+sessions-service-name+ #:+session-persistence-service-name+
   #:+session-projection-cache-service-name+ #:settings
   #:+approval-service-name+ #:+working-directory-service-name+))
