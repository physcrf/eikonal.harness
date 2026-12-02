;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the plugin through its own package and the composed
;;;; services through theirs: the session store and log, the projection registry
;;;; and the agent loop's turn-boundary projection, the LLM seam and its
;;;; scripted adapter, and the title service the provider registers with.

(defpackage #:eikonal.harness.native.session-title-first-prompt-llm/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.session-title-first-prompt-llm
                #:+first-prompt-plugin-name+
                #:+first-prompt-inject+
                #:+first-prompt-config-schema+
                #:validate-first-prompt-config
                #:session-title-first-prompt-select-messages
                #:apply-session-title-first-prompt-llm
                #:first-prompt-service #:make-first-prompt-service
                #:first-prompt-service-context #:first-prompt-service-configuration
                #:first-prompt-service-disposers
                #:session-title-first-prompt-llm)
  (:import-from #:cordis
                #:context-get
                #:context-plugin
                #:find-plugin-by-name
                #:make-context
                #:plugin-spec-callback
                #:plugin-spec-inject
                #:plugin-spec-name)
  (:import-from #:eikonal.harness.core.session
                #:+sessions-service-name+
                #:event-seq
                #:session-store
                #:session-store-create
                #:session-append
                #:session-id)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.session.session-title
                #:+session-title-service-name+
                #:session-title
                #:session-title-get
                #:session-title-refresh
                #:session-title-snapshot-message-seqs
                #:session-title-snapshot-source
                #:session-title-snapshot-title
                #:session-title-source-kind
                #:session-title-source-model
                #:session-title-source-provider)
  (:import-from #:eikonal.harness.native.agent
                #:+turn-boundary-projection-definition+)
  (:import-from #:eikonal.harness.native.llm
                #:adapter-resolve-model
                #:adapter-stream
                #:create-user-message
                #:llm-adapter
                #:llm-register-adapter
                #:llm-runtime
                #:llm-stream
                #:mark-agent-loop-request)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
