;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its reader, and its failure
;;;; family are resolved by the names a consumer would read.
;;;;
;;;; Four packages are imported from rather than used.  DSH.CORE.AGENT is needed
;;;; for the live agent the service validates and for the registry the tests
;;;; populate, so importing its class and registry functions keeps the scope
;;;; chain's own vocabulary out of scope.  DSH.CORE.SESSION builds the session a
;;;; real agent requires, DSH.LLM.LLM is what a caught failure's message and
;;;; cause are read back with, and DSH.UTIL.TIMEOUT supplies the abort signal the
;;;; platform would have given the original.

(defpackage #:dsh.interaction.user-questions/tests
  (:use #:cl #:fiveam #:cordis
        #:dsh.interaction.user-questions
        #:dsh.core.session)
  (:import-from #:dsh.core.agent
                #:agent
                #:+agents-service-name+
                #:agent-registry
                #:agent-registry-enter)
  (:import-from #:dsh.llm.llm
                #:harness-error-message
                #:harness-error-cause)
  (:import-from #:dsh.util.values
                #:deep-equal-json)
  (:import-from #:dsh.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))