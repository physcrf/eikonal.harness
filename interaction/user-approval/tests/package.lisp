;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its readers, and its two
;;;; closed vocabularies are resolved by the names a consumer would read.
;;;;
;;;; Five packages are imported from rather than used.  DSH.CORE.AGENT is needed
;;;; for the live agent the service asks about and for the injection the policy
;;;; switch queues, so importing its class and generic keeps `assemble-context-for's
;;;; own vocabulary out of scope.  DSH.CORE.SCOPE mints the agent-scoped contexts
;;;; the dispatch cases route through, DSH.CORE.SYSTEM-PROMPT is the registry the
;;;; request-time contribution joins, DSH.LLM.LLM is what a queued notice is read
;;;; back with, and DSH.UTIL.TIMEOUT supplies the abort signal the platform would
;;;; have given the original.

(defpackage #:dsh.interaction.user-approval/tests
  (:use #:cl #:fiveam #:cordis
        #:dsh.interaction.user-approval
        #:dsh.core.session)
  (:import-from #:dsh.core.agent
                #:agent
                #:agent-inject)
  (:import-from #:dsh.core.scope
                #:carrier-key-of
                #:create-scope
                #:scope-ctx)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-assemble)
  (:import-from #:dsh.llm.llm
                #:message-content
                #:message-source)
  (:import-from #:dsh.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
