;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; subpath outlets: `/types' and the root, which `index.ts' re-exports from
;;;; `types.ts' and `runtime-types.ts'.  A Common Lisp package has no subpath
;;;; exports, so everything the module publishes is exported from here.
;;;;
;;;; Three neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.SESSION imports what it reads: this module is a consumer of the
;;;; session log and the scope chain, and `use' would adopt the whole of each.

(defpackage #:eikonal.harness.core.agent
  (:use #:cl)
  (:import-from #:eikonal.harness.core.scope
                #:scope-of
                #:scope-target)
  (:import-from #:eikonal.harness.core.session
                #:event-data
                #:event-seq
                #:event-type
                #:inbox-spliced-event-inserted
                #:inbox-spliced-event-outcome
                #:inbox-spliced-event-removed-count
                #:inbox-spliced-event-removed-count-present-p
                #:session-append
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
                #:projection-handle-state-of
                #:session-projection-registry-register)
  (:export
   ;; the service name
   #:+agents-service-name+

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
   #:agent-registry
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

   ;; refusals this module authors itself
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
