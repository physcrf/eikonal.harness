;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose
;;;; `types.ts' carries no runtime content and whose `invariant.ts' companion
;;;; belongs to `dsh-invariants', which this port does not provide.
;;;;
;;;; Five neighbour vocabularies are imported rather than used, the way
;;;; DSH.CORE.AGENT imports what it reads: this module is a consumer of the
;;;; session log, of the live agent, of the scope chain, of the prompt registry,
;;;; and of two utilities, and `use' would adopt the whole of each.

(defpackage #:dsh.interaction.user-approval
  (:use #:cl)
  (:import-from #:dsh.core.session
                #:event-data
                #:event-type
                #:session-append
                #:session-at
                #:session-next-seq)
  (:import-from #:dsh.core.agent
                #:agent
                #:agent-inject
                #:agent-session)
  (:import-from #:dsh.core.scope
                #:scope-target)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-context
                #:system-prompt-get-context-order)
  (:import-from #:dsh.llm.llm
                #:create-user-message)
  (:import-from #:dsh.util.timeout
                #:abort-signal-aborted-p)
  (:import-from #:dsh.util.crypto
                #:random-uuid)
  (:export
   ;; the service name
   #:+approval-service-name+

   ;; the closed vocabularies
   #:+approval-outcomes+
   #:+approval-policies+

   ;; the policy write path
   #:set-approval-policy

   ;; the service
   #:approval-service
   #:approval-service-request
   #:approval-service-override-of
   #:approval-service-set-policy

   ;; failures
   #:user-approval-error
   #:user-approval-error-code
   #:invalid-approval-policy-error))
