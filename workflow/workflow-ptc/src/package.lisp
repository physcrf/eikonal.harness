;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.workflow.workflow-ptc
  (:use #:cl)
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
   #:set-waiter-callback))
