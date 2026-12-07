(defpackage #:eikonal.harness.api
  (:use #:cl)
  (:import-from #:eikonal.harness.native.user-questions #:user-question-error)
  (:import-from #:eikonal.harness.native.tools #:tool-approval-refused
                #:tool-approval-refused-outcome)
  (:import-from #:eikonal.harness.native.plan-mode #:plan-mode-error)
  (:import-from #:eikonal.harness.native.goal #:goal-error)
  (:import-from #:eikonal.harness.native.tools #:define-tool)
  (:import-from #:eikonal.harness.native.agent #:+agents-service-name+)
  (:import-from #:eikonal.harness.native.agent-preset-registry
                #:+agent-presets-service-name+)
  (:import-from #:eikonal.harness.native.goal #:+goal-service-name+)
  (:import-from #:eikonal.harness.native.llm-deepseek #:+default-models+)
  (:import-from #:eikonal.harness.native.permission-presets
                #:+permission-presets-service-name+)
  (:import-from #:eikonal.harness.native.plan-mode #:+plan-mode-service-name+)
  (:import-from #:eikonal.harness.native.sandbox-policy #:+sandbox-policy-service-name+)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+)
  (:import-from #:eikonal.harness.native.subagent #:+subagents-service-name+)
  (:import-from #:eikonal.harness.native.system-prompt #:+persona-prefix-section+
                #:+system-prompt-service-name+)
  (:import-from #:eikonal.harness.native.tools #:+tool-runtime-service-name+)
  (:import-from #:eikonal.harness.native.workflow #:+workflow-engine-service-name+)
  (:export
   #:open-session
   #:run-turn
   #:register-tool
   #:on-event
   #:approve
   #:checkpoint
   ;; correctly named entries; the pair above is deprecated
   #:set-approval-policy
   #:flush-session-store
   #:define-context-provider
   ;; value accessors a host keeps in hand
   #:agent-ctx #:agent-session
   #:event-type #:event-data #:event-time #:session-events
   #:context-get #:context-root
   #:execution-agent #:execution-name #:execution-arguments #:execution-call-id
   #:session-id #:session-derive-messages #:session-header
   #:session-header-agent-preset #:session-append
   #:host-tree-p #:context-fiber #:fiber-parent
   #:system-prompt-section #:system-prompt-get-section-order #:system-prompt-assemble
   #:tool-runtime-resolve #:tool-runtime-restrict
   #:tool-set-definitions
   #:goal-service-get #:goal-service-create #:goal-service-clear
   #:goal-service-pause #:goal-service-resume #:goal-service-edit
   #:permission-preset-service-current #:permission-preset-service-set
   #:plan-mode-controller-get #:plan-mode-controller-set
   #:context-service #:context-sections #:context-prompt
   #:execution-signal
   #:user-question-error #:tool-approval-refused #:tool-approval-refused-outcome
   #:plan-mode-error #:goal-error
   #:agent-cancel #:agent-id #:agent-when-idle
   #:agent-preset-registry-generation-for #:generation-mount #:preset-mount-tree
   #:entry-options #:entry-service #:tree-entries #:tree-host
   #:content-block-id #:last-assistant-stream-chunk
   #:catalog-model-id #:catalog-model-name
   #:sandbox-policy-resolve
   #:session-projection-registry-state-of
   #:subagent-runtime-start
   #:derive-turn-token-usage
   #:define-tool
   #:retry-approval
   #:settle-foreground-run
   #:+agents-service-name+ #:+agent-presets-service-name+ #:+goal-service-name+
   #:+default-models+ #:+permission-presets-service-name+
   #:+plan-mode-service-name+ #:+sandbox-policy-service-name+
   #:+session-projections-service-name+ #:+subagents-service-name+
   #:+persona-prefix-section+ #:+system-prompt-service-name+
   #:+tool-runtime-service-name+ #:+workflow-engine-service-name+))
