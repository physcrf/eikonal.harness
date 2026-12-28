;;;; package.lisp --- package definition
;;;;
;;;; The native port's own package.  One package for the module, because
;;;; upstream is one npm package whose `types.ts' carries no runtime content and
;;;; whose `invariant.ts' companion belongs to `dsh-invariants', which this port
;;;; does not provide.
;;;;
;;;; This module owns the whole vocabulary a consumer reads: the service key,
;;;; the two closed unions, the policy write path, the service protocol, and the
;;;; refusal family.  The module owns every name it publishes, so no re-export
;;;; shim is part of the surface.
;;;;
;;;; Four neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.AGENT imports what it reads: this module is a consumer of
;;;; the session log, of the live agent, of the scope chain, of the prompt
;;;; registry, and of three utilities, and `use' would adopt the whole of each.
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  HOST stays qualified
;;;; at the dispatch sites, as the sibling native packages keep it, because the
;;;; answerer waterfall is still the host's event bus.

(defpackage #:eikonal.harness.native.user-approval
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-boolean
    #:schema-const
    #:schema-default
    #:schema-object
    #:schema-union
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.session
                #:approval-policy-event-policy
                #:event-data
                #:event-type
                #:session-append)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-inject
                #:agent-session)
  (:import-from #:eikonal.harness.core.scope
                #:scope-target)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-context
                #:system-prompt-get-context-order)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register)
  (:export
   ;; the service name, the shared key the row provides under
   #:+approval-service-name+
   ;; the host-visible request event
   #:approval/request

   ;; the closed vocabularies
   #:+approval-outcomes+
   #:+approval-policies+

   ;; the policy write path
   #:set-approval-policy
   #:approval-required-p
   #:tool-allowed-p

   ;; the native service, its constructor, and its constructor arguments
   #:approval-service
   #:make-approval-service
   #:approval-service-configuration
   #:approval-service-context
   #:approval-service-projections
   #:approval-service-system-prompt
   #:approval-service-request
   #:approval-service-override-of
   #:approval-service-effective-policy
   #:approval-service-turn-open-p
   #:approval-service-set-policy

   ;; configuration and the projection definition
   #:+config-schema+
   #:+policy-schema+
   #:+approval-state-schema+
   #:validate-config
   #:resolve-configuration
   #:+approval-state-projection-definition+
   #:+policy-context-name+

   ;; failures
   #:user-approval-error
   #:user-approval-error-code
   #:invalid-approval-policy-error))
