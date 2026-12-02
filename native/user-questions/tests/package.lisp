;;;; package.lisp --- test package
;;;;
;;;; The native package is used, because the service, its constructor arguments,
;;;; its readers, and its failure family are resolved by the names a consumer
;;;; would read.
;;;;
;;;; The compat bridge is imported because the fixture mounts the native service
;;;; through NATIVE-CONTEXT-PLUGIN with `:provide nil': the live agent registry
;;;; the service takes as a constructor argument is resolved with HOST-SERVICE,
;;;; and the fixture keeps the constructed instance instead of reading it from a
;;;; context key.
;;;;
;;;; Four packages are imported from rather than used.  EIKONAL.HARNESS.CORE.AGENT is
;;;; needed for the live agent the service validates and for the registry the
;;;; tests populate, so importing its class and registry functions keeps the
;;;; scope chain's own vocabulary out of scope.  EIKONAL.HARNESS.CORE.SESSION builds
;;;; the session a real agent requires, EIKONAL.HARNESS.LLM.LLM is what a caught failure's
;;;; message and cause are read back with, and EIKONAL.HARNESS.UTIL.TIMEOUT supplies the
;;;; abort signal the platform would have given the original.

(defpackage #:eikonal.harness.native.user-questions/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.native.user-questions
        #:eikonal.harness.native.session)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:+agents-service-name+
                #:agent-registry
                #:agent-registry-enter)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error.message
                #:harness.error.cause)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:native-context-plugin)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
