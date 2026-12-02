;;;; package.lisp --- package definition for the native agent registry seam
;;;;
;;;; Port of EIKONAL.HARNESS.CORE.AGENT.  One package for the module, because
;;;; upstream is one npm package whose runtime entries `index.ts' re-exports; a
;;;; Common Lisp package has no subpath exports, so everything the module
;;;; publishes is exported from here.
;;;;
;;;; The package is the native port's own, and the native service protocol is USEd
;;;; because AGENT-REGISTRY is a DEFINE-SERVICE class whose ACTIVATE and
;;;; DEACTIVATE are specializations.
;;;;
;;;; The shared vocabulary is imported, not re-authored.  Five families have to be
;;;; the SAME objects under both spellings while the tree row still mounts the
;;;; legacy plugin:
;;;;
;;;;   The service key
;;;;     +AGENTS-SERVICE-NAME+ is the key a consumer resolves the service by, and a
;;;;     second package spelling the same name would intern a second symbol.  The
;;;;     adapter's `:provide' alist maps the native service onto this exact
;;;;     symbol, so both sides must name one key.
;;;;
;;;;   The live interface and the pending-work interface
;;;;     AGENT, INBOX, and AGENT-FACTORY are classes the legacy agent loop
;;;;     subclasses and implements; their accessors and generic functions are
;;;;     what a backend overrides.  A native consumer resolves those methods
;;;;     through the same generic functions only if the symbols are shared.
;;;;
;;;;   The value shapes
;;;;     AGENT-EVENT-DISPATCH, CONSUMED-WORK, and MODEL-SELECTION-REF are
;;;;     structures passed between the dispatch, the fold, and the installers.
;;;;     Two definitions would be two types and a mixed caller's reader would
;;;;     fail its argument check.
;;;;;
;;;;   The host projection definition
;;;;     +TURN-BOUNDARY-STATE-SCHEMA+ and +TURN-BOUNDARY-PROJECTION-DEFINITION+
;;;;     are the fold unit the registry registers.  The registry's own reader and
;;;;     a consumer that registers the unit from a native constant must hand the
;;;;     projection registry one definition.
;;;;
;;;;   The refusal family
;;;;     The legacy registry still signals the legacy conditions, and a native
;;;;     consumer catches them with the names this package exports.  Two packages
;;;;     spelling one condition would be two classes and no handler would catch
;;;;     the other one.
;;;;
;;;; The registry's own aggregate is shared for the same reason.  The legacy plain
;;;; functions read the slots `%STORE', `%ORDER', `%FACTORY',
;;;; `%TURN-BOUNDARY-HANDLE', and `%INITIATOR-STATE', the entry structure, and the
;;;; initiator's dynamic variable.  The native class names its slots with those
;;;; same accessor symbols, so a legacy consumer operates on a native instance and
;;;; a native consumer operates on the legacy provider the tree still mounts.  The
;;;; bridge goes away with the legacy package.
;;;;
;;;; CORDIS supplies the event bus and the service bridge.  No body resolves a
;;;; service through CORDIS:CONTEXT-GET: the projection registry and the status
;;;; listener capability arrive as constructor arguments.

(defpackage #:eikonal.harness.native.agent
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:cordis
                #:context-effect
                #:context-events
                #:context-fiber
                #:context-logger
                #:context-on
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
  (:import-from #:eikonal.harness.core.session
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
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.core.agent
                ;; the service key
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

                ;; the pending work interface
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

                ;; the host projection unit
                #:+turn-boundary-state-schema+
                #:+turn-boundary-projection-definition+

                ;; the fused dispatcher's value shape
                #:agent-event-dispatch
                #:agent-event-dispatch-p
                #:agent-event-dispatch-agent
                #:agent-event-dispatch-carrier
                #:%make-agent-event-dispatch

                ;; the consumed-work fold's value shape
                #:consumed-work
                #:consumed-work-end
                #:consumed-work-dropped-unrun
                #:%make-consumed-work

                ;; the model selection's value shape
                #:model-selection
                #:model-selection-ref
                #:make-model-selection-ref
                #:model-selection-ref-current
                #:model-selection-ref-assembled

                ;; the registry's own aggregate, shared with the legacy functions
                #:%store
                #:%order
                #:%factory
                #:%turn-boundary-handle
                #:%initiator-state
                #:*initiator-scope*
                #:%make-agent-entry
                #:agent-entry-id
                #:agent-entry-agent
                #:agent-entry-owner
                #:agent-entry-carrier
                #:agent-entry-announced
                #:agent-entry-announcing
                #:agent-entry-detach-requested

                ;; the refusal family
                #:agent-error
                #:agent-error-code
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
                #:unimplemented-operation-error-operation)
  (:export
   ;; the service name, re-exported so every consumer import names one symbol
   #:+agents-service-name+

   ;; the native service and its constructor arguments
   #:agent-registry
   #:make-agent-registry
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
