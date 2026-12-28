;;;; package.lisp --- package definition
;;;;
;;;; The native port's own package.  One package for the module, because
;;;; upstream is one npm package whose `types.ts' carries no runtime content;
;;;; everything the module publishes is exported from here, including the
;;;; service-name constant a consumer resolves the service by.
;;;;
;;;; Four neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.AGENT imports what it reads: this module is a consumer
;;;; of the live agent registry, of the scope chain, of the harness failure
;;;; base, and of the abort signal, and `use' would adopt the whole of each.
;;;; The native service protocol is USEd because this module defines one
;;;; service whose ACTIVATE and DEACTIVATE are specializations.  HOST stays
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
  (:export
   ;; the service name
   #:+user-questions-service-name+
   ;; the host-visible request event
   #:user-questions/request

   ;; the service and its constructor arguments
   #:user-question-service
   #:make-user-question-service
   #:user-question-service-context
   #:user-question-service-agents
   #:user-question-service-waits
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
