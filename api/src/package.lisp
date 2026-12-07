(defpackage #:eikonal.harness.api
  (:use #:cl)
  (:import-from #:eikonal.harness.native.user-questions #:user-question-error)
  (:import-from #:eikonal.harness.native.tools #:tool-approval-refused
                #:tool-approval-refused-outcome)
  (:import-from #:eikonal.harness.native.plan-mode #:plan-mode-error)
  (:import-from #:eikonal.harness.native.goal #:goal-error)
  (:export
   #:open-session
   #:run-turn
   #:register-tool
   #:on-event
   #:approve
   #:checkpoint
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
   #:goal-service-get #:goal-service-create #:goal-service-clear
   #:goal-service-pause #:goal-service-resume #:goal-service-edit
   #:permission-preset-service-current #:permission-preset-service-set
   #:plan-mode-controller-get #:plan-mode-controller-set
   #:context-service #:context-sections #:context-prompt
   #:execution-signal
   #:user-question-error #:tool-approval-refused #:tool-approval-refused-outcome
   #:plan-mode-error #:goal-error))
