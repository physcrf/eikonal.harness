;;;; package.lisp --- package definition
;;;;
;;;; The native port's own package.  One package for the module, because
;;;; upstream is one npm package whose `types.ts' carries no runtime content;
;;;; everything the module publishes is exported from here.
;;;;
;;;; +USER-QUESTIONS-SERVICE-NAME+ is imported, not redefined
;;;;   It is the key a consumer resolves the service by, and two packages
;;;;   spelling the same name intern two different symbols.  The tree row maps
;;;;   the native service to this exact symbol through the adapter's `:provide'
;;;;   alist, so both sides must name one symbol.  Re-exporting the imported
;;;;   symbol keeps the native package's published surface the same as the
;;;;   legacy one's.
;;;;
;;;; The legacy accessors are specialized in INDEX.LISP
;;;;   The legacy package's `user-question-service-waits' is a CLOS accessor
;;;;   generic, and its `ask'/`ask-timed' functions read the service's context
;;;;   through CORDIS:SERVICE-CTX.  Consumers still call those with whatever the
;;;;   tree provides under the shared service name; the compatibility methods in
;;;;   INDEX.LISP make both work on this class unchanged until consumers switch
;;;;   their imports to this package.
;;;;
;;;; Four neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.AGENT imports what it reads: this module is a consumer
;;;; of the live agent registry, of the scope chain, of the harness failure
;;;; base, and of the abort signal, and `use' would adopt the whole of each.
;;;; The native service protocol is USEd because this module defines one
;;;; service whose ACTIVATE and DEACTIVATE are specializations.  CORDIS stays
;;;; qualified at the dispatch sites, as the sibling native packages keep it,
;;;; because the answerer waterfall is still the host's event bus.

(defpackage #:eikonal.harness.native.user-questions
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-registry-get
                #:agent-registry-roots)
  (:import-from #:eikonal.harness.core.scope
                #:scope-target)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error
                #:harness.error.code)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.interaction.user-questions
                #:+user-questions-service-name+)
  (:export
   ;; the service name, the shared key the row provides under
   #:+user-questions-service-name+

   ;; the service and its constructor arguments
   #:user-question-service
   #:make-user-question-service
   #:user-question-service-context
   #:user-question-service-agents
   #:user-question-service-waits
   #:user-question-service-disposers
   #:user-question-service-ask
   #:user-question-service-ask-timed
   #:timed-wait-registered-p
   #:+max-timed-wait-ms+

   ;; timed.lisp --- the foreground timed wait
   #:timed-question-wait
   #:timed-question-wait-call-id
   #:timed-question-wait-deadline
   #:timed-question-wait-closed-p
   #:+max-timer-delay-ms+
   #:validate-timed-wait
   #:make-timed-question-wait
   #:timed-wait-remaining
   #:timed-wait-expired-p
   #:attach-wait-frame
   #:close-timed-wait
   #:timed-out-question
   #:duplicate-wait-question
   #:register-timed-wait
   #:release-timed-wait

   ;; failures
   #:user-question-error
   #:user-question-error-code))
