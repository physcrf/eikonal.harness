;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its reader, and its failure
;;;; family are resolved by the names a consumer would read.
;;;;
;;;; Four packages are imported from rather than used.  EIKONAL.HARNESS.CORE.AGENT is needed
;;;; for the live agent the service validates and for the registry the tests
;;;; populate, so importing its class and registry functions keeps the scope
;;;; chain's own vocabulary out of scope.  EIKONAL.HARNESS.CORE.SESSION builds the session a
;;;; real agent requires, EIKONAL.HARNESS.LLM.LLM is what a caught failure's message and
;;;; cause are read back with, and EIKONAL.HARNESS.UTIL.TIMEOUT supplies the abort signal the
;;;; platform would have given the original.

(defpackage #:eikonal.harness.interaction.user-questions/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.interaction.user-questions
        #:eikonal.harness.core.session)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:+agents-service-name+
                #:agent-registry
                #:agent-registry-enter)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error.message
                #:harness.error.cause)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
