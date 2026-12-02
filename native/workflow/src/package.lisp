;;;; package.lisp --- package definition for the native workflow seam
;;;;
;;;; The package is the native port's own, and the native service protocol is
;;;; USEd because WORKFLOW-ENGINE-BASE is a DEFINE-SERVICE class whose ACTIVATE
;;;; and DEACTIVATE are specializations.
;;;;
;;;; Every name in the seam is now authored here: +WORKFLOW-ENGINE-SERVICE-NAME+,
;;;; the two closed vocabularies, WORKFLOW-ERROR and its accessors, the identity
;;;; block structures, the event bus and run structures, and the abstract engine
;;;; class.  The retired EIKONAL.HARNESS.WORKFLOW.WORKFLOW package is no longer a
;;;; dependency, so an implementation subclasses one engine class and a
;;;; composition resolves one service key.
;;;;
;;;; The key a consumer resolves the engine by is +WORKFLOW-ENGINE-SERVICE-NAME+,
;;;; whose value is this package's own WORKFLOW-ENGINE symbol.  The compat
;;;; adapter's `:provide' alist maps an engine's native service name onto that
;;;; exact object.

(defpackage #:eikonal.harness.native.workflow
  (:use #:cl #:eikonal.harness.native.service)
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
   ;; the standalone event bus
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
   ;; the abstract engine service and its capabilities
   #:workflow-engine-base
   #:make-workflow-engine-base
   #:workflow-engine-base-disposers
   #:workflow-engine-emitter
   #:workflow-engine-warn
   #:workflow-engine-start
   #:workflow-emit-event))
