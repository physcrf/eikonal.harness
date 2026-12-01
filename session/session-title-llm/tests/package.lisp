;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session store and log, the
;;;; LLM seam and its scripted adapter, and the timeout seam the deadline is read
;;;; through.

(defpackage #:eikonal.harness.session.session-title-llm/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.session.session-title-llm
                #:+session-title-timeout-code+
                #:+session-title-llm-config-schema+
                #:session-title-llm-config-fields
                #:resolve-session-title-llm-config
                #:register-session-title-llm-provider
                #:generate-session-title-with-llm
                #:session-title-llm-error
                #:session-title-llm-error-message)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get)
  (:import-from #:eikonal.harness.core.session
                #:+sessions-service-name+
                #:session-store
                #:session-store-create
                #:session-id
                #:session-append
                #:session-events
                #:event-type
                #:event-data
                #:event-seq)
  (:import-from #:eikonal.harness.native.llm
                #:adapter-resolve-model
                #:adapter-stream
                #:content-block-type
                #:create-user-message
                #:harness.error.code
                #:harness.error.message
                #:llm-adapter
                #:llm-error
                #:llm-register-adapter
                #:llm-runtime)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-abort
                #:make-abort-signal
                #:timeout-reason
                #:timeout-reason-code)
  (:export #:run-tests))
