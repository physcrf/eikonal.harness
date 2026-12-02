;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose
;;;; `types.ts' carries no runtime content.  Everything the module publishes is
;;;; exported from here.
;;;;
;;;; Four neighbour vocabularies are imported rather than used, the way
;;;; EIKONAL.HARNESS.CORE.AGENT imports what it reads: this module is a consumer of the live
;;;; agent registry, of the scope chain, of the harness failure base, and of the
;;;; abort signal, and `use' would adopt the whole of each.

(defpackage #:eikonal.harness.interaction.user-questions
  (:use #:cl)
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

   ;; the service
   #:user-question-service
   #:user-question-service-ask
   #:user-question-service-ask-timed
   #:user-question-service-waits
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
