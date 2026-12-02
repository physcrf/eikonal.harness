;;;; package.lisp --- package definition for the native plan engine
;;;;
;;;; One package for the module, because upstream is one npm package with four
;;;; source files: `runtime.ts' (agent options, caps, phase/log), `index.ts' (the
;;;; combinators and slot pool), `plan.ts' equivalent (the declarative plan), and
;;;; the engine.  A Common Lisp package has no subpath exports, so everything the
;;;; module publishes is exported from here.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the workflow seam lends the failure vocabulary, the identity block,
;;;; the run structure, the abstract engine, the event dispatcher, and the service
;;;; key; the jobs seam lends the synchronous completion wait; the subagent seam
;;;; lends the child runtime.  The native service protocol is USEd because
;;;; WORKFLOW-PTC is a plain native service subclass.

(defpackage #:eikonal.harness.native.workflow-ptc
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-default
    #:schema-min
    #:schema-number
    #:schema-object
    #:schema-string
    #:schema-validate)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.native.subagent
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
  (:import-from #:eikonal.harness.native.workflow
                #:+workflow-error-codes+
                #:+workflow-engine-service-name+
                #:fatal-workflow-error-p
                #:make-workflow-run
                #:workflow-engine-base
                #:workflow-engine-base-disposers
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
                #:workflow-run-value)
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
   ;; the plan and the engine service
   #:+plan-step-kinds+
   #:plan-call-from-json
   #:plan-from-json
   #:execute-plan
   #:resolve-engine-config
   #:+config-schema+
   #:+workflow-engine-service-name+
   #:subagent-child-runner
   #:workflow-ptc
   #:make-workflow-ptc
   #:workflow-ptc-configuration
   #:workflow-ptc-subagents
   #:workflow-ptc-disposers
   #:engine-config
   #:engine-runner))
