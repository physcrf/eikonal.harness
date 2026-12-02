;;;; package.lisp --- package definition for the native agent registry seam
;;;;
;;;; Port of the retired EIKONAL.HARNESS.CORE.AGENT system.  One package for the
;;;; module, because upstream is one npm package whose runtime entries `index.ts'
;;;; re-exports; a Common Lisp package has no subpath exports, so everything the
;;;; module publishes is exported from here.
;;;;
;;;; The package is the native port's own, and the native service protocol is USEd
;;;; because AGENT-REGISTRY is a DEFINE-SERVICE class whose ACTIVATE and
;;;; DEACTIVATE are specializations.
;;;;
;;;; Everything the module published is authored here now:
;;;;
;;;;   The service key
;;;;     +AGENTS-SERVICE-NAME+ names the service a consumer resolves and the row's
;;;;     `:provide' maps onto.
;;;;
;;;;   The live interface and the pending-work interface
;;;;     AGENT, INBOX, and AGENT-FACTORY are the classes a backend subclasses and
;;;;     implements; their accessors and generic functions are what a backend
;;;;     overrides.
;;;;
;;;;   The value shapes
;;;;     AGENT-EVENT-DISPATCH, CONSUMED-WORK, and MODEL-SELECTION-REF are the
;;;;     structures passed between the dispatch, the fold, and the installers.
;;;;
;;;;   The host projection definition
;;;;     +TURN-BOUNDARY-STATE-SCHEMA+ and +TURN-BOUNDARY-PROJECTION-DEFINITION+
;;;;     are the fold unit the registry registers.
;;;;
;;;;   The refusal family
;;;;     AGENT-ERROR and its subclasses are the conditions the registry signals.
;;;;
;;;;   The registry's aggregate
;;;;     The class's slots name `%STORE', `%ORDER', `%FACTORY',
;;;;     `%TURN-BOUNDARY-HANDLE', and `%INITIATOR-STATE'; AGENT-ENTRY and
;;;;     *INITIATOR-SCOPE* complete the aggregate.
;;;;
;;;; CORDIS supplies the event bus and the service bridge.  The registry itself
;;;; takes the projection registry and the status-listener capability as
;;;; constructor arguments; only the loadable `agent-registry' plugin reads the
;;;; surrounding tree, to build the same instance from a row that names a plugin.

(defpackage #:eikonal.harness.native.agent
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-any
    #:schema-const
    #:schema-natural
    #:schema-object
    #:schema-union)
  (:import-from #:host
                #:context-effect
                #:context-emit
                #:context-events
                #:context-fiber
                #:context-get
                #:context-logger
                #:context-on
                #:context-provide
                #:context-root
                #:context-serial
                #:context-waterfall
                #:events-dispatch
                #:fiber-parent
                #:fiber-state
                #:logger-warn
                #:service-config
                #:service-ctx)
  (:import-from #:eikonal.harness.core.scope
                #:scope-target)
  (:import-from #:eikonal.harness.native.session
                #:event-seq
                #:event-type
                #:inbox-spliced-event-inserted
                #:inbox-spliced-event-outcome
                #:inbox-spliced-event-removed-count-present-p
                #:session-id
                #:session-request-header
                #:step-start-event-turn
                #:turn-end-event-reason
                #:turn-end-event-turn
                #:turn-start-event-turn)
  (:import-from #:eikonal.harness.native.llm
                #:bound-context-summary
                #:create-user-message
                #:encode-message)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register)
  (:export
   ;; the service name, re-exported so every consumer import names one symbol
   #:+agents-service-name+

   ;; the native service and its constructor arguments
   #:agent-registry
   #:make-agent-registry
   #:mount-agent-registry
   #:agent-registry-service-context
   #:agent-registry-service-projections
   #:agent-registry-service-on
   #:agent-registry-disposers

   ;; the live agent interface
   #:agent
   #:agent-id
   #:agent-options
   #:agent-session
   #:agent-inbox
   #:agent-status
   #:agent-ctx
   #:agent-cancel
   #:agent-when-idle
   #:agent-run-maintenance
   #:agent-send
   #:agent-followup
   #:agent-steer
   #:agent-inject
   #:make-agent-options
   #:agent-options-provider
   #:agent-options-model
   #:agent-options-reasoning-effort
   #:agent-options-max-tokens

   ;; the agent-owned pending work interface
   #:inbox
   #:inbox-next-turn
   #:inbox-next-step
   #:inbox-clear
   #:inbox-append
   #:inbox-prepend
   #:inbox-replace
   #:inbox-remove
   #:inbox-splice

   ;; the creation factory
   #:agent-factory
   #:agent-factory-create-agent
   #:agent-factory-resume

   ;; the host projection of turn and step boundaries
   #:+turn-boundary-state-schema+
   #:+turn-boundary-projection-definition+

   ;; the registry
   #:agent-registry-create
   #:agent-registry-resume
   #:agent-registry-set-factory
   #:agent-registry-register
   #:agent-registry-enter
   #:agent-registry-announce
   #:agent-registry-get
   #:agent-registry-turn-boundary-of
   #:agent-registry-is-owned-by
   #:agent-registry-list
   #:agent-registry-roots
   #:agent-registry-current-initiator
   #:agent-registry-require-initiator
   #:agent-registry-with-initiator
   #:agent-registry-without-initiator

   ;; agent-scoped dispatch
   #:agent-carrier
   #:agent-events
   #:agent-event-dispatch
   #:agent-event-dispatch-p
   #:agent-event-dispatch-agent
   #:agent-event-dispatch-carrier
   #:agent-dispatch-emit
   #:agent-dispatch-serial
   #:agent-dispatch-waterfall
   #:emit-agent-event
   #:assemble-context-for

   ;; one agent log's account of the work it consumed
   #:consumed-work
   #:consumed-work-end
   #:consumed-work-dropped-unrun
   #:fold-consumed-work

   ;; agent-scoped model selection
   #:model-selection
   #:make-model-selection
   #:model-selection-provider
   #:model-selection-model
   #:model-selection-reasoning-effort
   #:model-selection-ref
   #:make-model-selection-ref
   #:model-selection-ref-current
   #:model-selection-ref-assembled
   #:install-model-selection

   ;; refusals this module re-exports, so one handler catches both spellings
   #:agent-error #:agent-error-code
   #:factory-already-registered-error
   #:agent-id-mismatch-error
   #:agent-id-mismatch-error-actual
   #:agent-id-mismatch-error-expected
   #:agent-already-registered-error
   #:agent-already-registered-error-id
   #:agent-not-live-error
   #:agent-not-live-error-id
   #:agent-already-announced-error
   #:agent-already-announced-error-id
   #:initiator-scope-disposed-error
   #:no-initiator-error
   #:no-agent-factory-error
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation))
