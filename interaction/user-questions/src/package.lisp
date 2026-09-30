;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose
;;;; `types.ts' carries no runtime content.  Everything the module publishes is
;;;; exported from here.
;;;;
;;;; Four neighbour vocabularies are imported rather than used, the way
;;;; DSH.CORE.AGENT imports what it reads: this module is a consumer of the live
;;;; agent registry, of the scope chain, of the harness failure base, and of the
;;;; abort signal, and `use' would adopt the whole of each.

(defpackage #:dsh.interaction.user-questions
  (:use #:cl)
  (:import-from #:dsh.core.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-registry-get
                #:agent-registry-roots)
  (:import-from #:dsh.core.scope
                #:scope-target)
  (:import-from #:dsh.llm.llm
                #:harness-error
                #:harness-error-code)
  (:import-from #:dsh.util.timeout
                #:abort-signal-aborted-p)
  (:export
   ;; the service name
   #:+user-questions-service-name+

   ;; the service
   #:user-question-service
   #:user-question-service-ask

   ;; failures
   #:user-question-error
   #:user-question-error-code))