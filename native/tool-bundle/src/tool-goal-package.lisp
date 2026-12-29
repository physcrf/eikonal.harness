;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with three
;;;; source files: `index.ts' carries the three tool definitions, the policy
;;;; section, and the plugin; `authority.ts' the execution-time authority checks;
;;;; and `wrapup.ts' the closing-message instruction one autonomous terminal
;;;; update defers.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the tool schema compiler and registry, the prompt registry and its
;;;; placement table, the agent registry and its live agents, the session log's
;;;; event readers, the projection registry's state reader, the goal service, and
;;;; the llm seam's harness error and message builders.

(defpackage #:eikonal.harness.native.tool-goal
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-default
    #:schema-min
    #:schema-number
    #:schema-step)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.native.llm
                #:define-harness-error
                #:bound-context-summary
                #:create-user-message
                #:message-source
                #:harness.error
                #:harness.error.code
                #:harness.error.message)
  (:import-from #:eikonal.harness.native.session
                #:event-data
                #:event-type
                #:session-events
                #:event-message)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-registry-turn-boundary-of
                #:agent-id
                #:agent-registry-current-initiator
                #:agent-registry-get
                #:agent-registry-roots
                #:agent-session
                #:agent-status)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register
                #:tool-definition-plist
                #:tool-argument-raw)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-get-section-order
                #:system-prompt-section)
  (:import-from #:eikonal.harness.native.goal
                #:+goal-service-name+
                #:+max-safe-integer+
                #:goal-service-block
                #:goal-service-complete
                #:goal-service-create
                #:goal-service-edit
                #:goal-service-get
                #:goal-service-pause
                #:goal-service-resume)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry-state-of)
  (:export
   ;; the module's own names
   #:+tool-goal-name+
   #:+tool-goal-inject+
   #:tool-goal-config
   #:make-tool-goal-config
   #:tool-goal-config-blocked-after-consecutive-rounds
   #:+default-blocked-after-consecutive-rounds+

   ;; the deployment policy and the entry point
   #:resolve-tool-goal-config
   #:goal-tool-guidance
   #:register-tool-goal
   #:goal-tool-service #:make-goal-tool-service
   #:goal-tool-service-configuration #:goal-tool-service-services
   #:goal-tool-service-disposer

   ;; the argument and value projections
   #:goal-ref
   #:goal-value

   ;; the execution-time authority checks
   #:goal-tool-execution
   #:goal-tool-run
   #:goal-tool-run-agent
   #:goal-tool-run-events
   #:goal-tool-run-open-turn-start-seq
   #:require-direct-human
   #:completion-authority

   ;; the closing-message instruction
   #:render-wrapup-context

   ;; the plugin symbol
   #:tool-goal

   ;; the refusals this module authors itself
   #:goal-tool-error
   #:goal-tool-error-code
   #:goal-tool-agent-required-error
   #:goal-tool-driver-required-error
   #:goal-tool-authority-required-error
   #:goal-tool-invalid-update-error
   #:goal-tool-resume-paused-error
   #:goal-tool-block-threshold-error
   #:goal-tool-config-error)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-defer-context))
