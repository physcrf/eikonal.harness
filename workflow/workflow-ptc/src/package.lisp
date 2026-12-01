;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.workflow.workflow-ptc
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.subagent.subagent
                #:+subagents-service-name+
                #:subagent-runtime-start
                #:subagent-run-result
                #:subagent-run-dispose
                #:subagent-result-structured-p
                #:subagent-result-structured
                #:subagent-result-output)
  (:import-from #:eikonal.harness.native.jobs
                #:job-completion-await)
  ;; The failure vocabulary and the engine seam belong to the seam package: a
  ;; composition observes one class and resolves one service name, not one per
  ;; engine implementation.
  (:import-from #:eikonal.harness.workflow.workflow
                #:+workflow-error-codes+
                #:+workflow-engine-service-name+
                #:fatal-workflow-error-p
                #:make-workflow-run
                #:workflow-engine-base
                #:workflow-engine-start
                #:workflow-emit-event
                #:workflow-error
                #:workflow-error-code
                #:workflow-error-fatal-p
                #:workflow-error-message
                #:workflow-fail
                #:workflow-meta-from-json
                #:workflow-meta-to-json
                #:workflow-run
                #:workflow-run-agents-started
                #:workflow-run-error
                #:workflow-run-id
                #:workflow-run-meta
                #:workflow-run-status
                #:workflow-run-value
                #:workflow-settle)
  (:export
   #:workflow-error
   #:workflow-error-code
   #:workflow-error-message
   #:workflow-error-fatal-p
   #:fatal-workflow-error-p
   #:+workflow-error-codes+
   #:+supported-agent-options+
   #:+deferred-agent-options+
   #:read-agent-options
   #:default-label
   #:output-text
   #:assert-agent-cap
   #:assert-item-cap
   #:check-phase
   #:check-log
   #:run-parallel
   #:run-pipeline
   #:agent-slot-pool
   #:make-agent-slot-pool
   #:agent-slot-pool-active
   #:acquire-agent-slot
   #:release-agent-slot
   #:set-waiter-callback
   ;; the plan and the engine plugin
   #:+plan-step-kinds+
   #:plan-call-from-json
   #:plan-from-json
   #:execute-plan
   #:resolve-engine-config
   #:+config-schema+
   #:+workflow-engine-service-name+
   #:subagent-child-runner
   #:engine-config
   #:engine-runner
   #:workflow-ptc))
