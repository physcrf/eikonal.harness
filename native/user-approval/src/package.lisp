;;;; package.lisp --- package definition
;;;;
;;;; The native port's own package.  One package for the module, because
;;;; upstream is one npm package whose `types.ts' carries no runtime content and
;;;; whose `invariant.ts' companion belongs to `dsh-invariants', which this port
;;;; does not provide.
;;;;
;;;; Five names are imported from the legacy module rather than re-authored,
;;;; because their identity is what makes the migration work:
;;;;
;;;;   +APPROVAL-SERVICE-NAME+
;;;;     The key a consumer resolves the service by.  The adapter's `:provide'
;;;;     alist maps the native service onto this exact symbol, so both sides must
;;;;     name one key.  Re-exporting the imported symbol keeps the native
;;;;     package's published surface the same as the legacy one's.
;;;;
;;;;   +APPROVAL-OUTCOMES+ and +APPROVAL-POLICIES+
;;;;     The two closed vocabularies.  A second package spelling the same lists
;;;;     would produce different objects under EQ, and consumers compare them with
;;;;     MEMBER/EQL; re-exporting the legacy values keeps one vocabulary.
;;;;
;;;;   The refusal family
;;;;     USER-APPROVAL-ERROR, USER-APPROVAL-ERROR-CODE, and
;;;;     INVALID-APPROVAL-POLICY-ERROR are imported from the legacy module.  The
;;;;     legacy SET-APPROVAL-POLICY still signals that class and a consumer may
;;;;     catch it under either package; two packages spelling the same condition
;;;;     would be two CLOS classes, and a handler written against one would not
;;;;     catch the other.  The native package re-exports the one family.
;;;;
;;;; The legacy internal accessor %STATE-HANDLE is the fourth bridge anchor.
;;;; APPROVAL-SERVICE-REQUEST, -OVERRIDE-OF, and -SET-POLICY are ordinary
;;;; functions in both modules, so they cannot be specialized; they read the
;;;; retained projection handle through that accessor.  The native class names
;;;; its handle slot with the legacy accessor (see INDEX.LISP), which lets either
;;;; spelling of the protocol run over either class while the tree row is still
;;;; the source plugin.  The legacy system remains a dependency for exactly these
;;;; anchors until the row is swapped and the source system can retire.
;;;;
;;;; Four neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.AGENT imports what it reads: this module is a consumer of
;;;; the session log, of the live agent, of the scope chain, of the prompt
;;;; registry, and of three utilities, and `use' would adopt the whole of each.
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  CORDIS stays qualified
;;;; at the dispatch sites, as the sibling native packages keep it, because the
;;;; answerer waterfall is still the host's event bus.

(defpackage #:eikonal.harness.native.user-approval
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.core.session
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
  (:import-from #:eikonal.harness.interaction.user-approval
                ;; the key a consumer resolves the service by
                #:+approval-service-name+
                ;; the closed vocabularies, re-exported so the values are one object
                #:+approval-outcomes+
                #:+approval-policies+
                ;; the refusal family the legacy module still signals
                #:user-approval-error
                #:user-approval-error-code
                #:invalid-approval-policy-error)
  (:export
   ;; the service name, the shared key the row provides under
   #:+approval-service-name+

   ;; the closed vocabularies
   #:+approval-outcomes+
   #:+approval-policies+

   ;; the policy write path
   #:set-approval-policy

   ;; the native service, its constructor, and its constructor arguments
   #:approval-service
   #:make-approval-service
   #:approval-service-configuration
   #:approval-service-context
   #:approval-service-projections
   #:approval-service-system-prompt
   #:approval-service-disposers
   #:approval-service-request
   #:approval-service-override-of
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
