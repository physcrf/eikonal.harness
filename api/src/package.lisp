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
   #:set-approval-policy
   #:flush-session-store
   #:approve
   #:checkpoint
   #:define-context-provider
   #:context-sections
   #:context-prompt
   #:define-tool))
