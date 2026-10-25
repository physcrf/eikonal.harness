;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.workflow.workflow
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
   #:+workflow-event-names+
   ;; failures and the identity block
   #:+workflow-engine-service-name+
   #:workflow-error
   #:workflow-error-code
   #:workflow-error-message
   #:workflow-error-fatal-p
   #:fatal-workflow-error-p
   #:workflow-fail
   #:+workflow-error-codes+
   #:workflow-meta
   #:make-workflow-meta
   #:workflow-meta-name
   #:workflow-meta-description
   #:workflow-meta-when-to-use
   #:workflow-meta-phases
   #:workflow-meta-from-json
   #:workflow-meta-to-json
   #:workflow-phase
   #:make-workflow-phase
   #:workflow-phase-title
   #:workflow-phase-detail
   #:workflow-phase-provider
   #:workflow-phase-model
   #:workflow-engine
   #:make-workflow-engine
   #:workflow-engine-listeners
   #:workflow-on
   #:workflow-emit
   #:workflow-run
   #:make-workflow-run
   #:workflow-run-meta
   #:workflow-run-status
   #:workflow-run-value
   #:workflow-run-error
   #:workflow-run-agents-started
   #:workflow-settle
   #:workflow-engine-disposed-p
   #:workflow-engine-dispose
   #:workflow-engine-base
   #:workflow-engine-start
   #:workflow-emit-event))
