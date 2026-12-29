;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session store and log, the
;;;; projection registry, the agent loop's turn-boundary projection, the message
;;;; builder and the LLM stream, the agent-loop request marker, and the JSON
;;;; comparison.
;;;;
;;;; The native bridge is imported too, because the fixture mounts the service
;;;; through NATIVE-CONTEXT-PLUGIN with `:provide nil`: the dependency instances
;;;; are resolved with HOST-SERVICE, and the two listener capabilities and the
;;;; warning sink are what the constructor takes instead of a context lookup.

(defpackage #:eikonal.harness.native.session-title/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.session-title
                #:+session-title-service-name+
                #:+session-title-inject+
                #:+title-projection-key+
                #:+title-input-projection-key+
                #:+first-prompt-mode+
                #:+all-prompts-mode+
                #:make-session-title-config
                #:session-title-config-fallback-max-words
                #:session-title-config-fallback-max-bytes
                #:session-title-config-max-title-bytes
                #:+title-projection-schema+
                #:+title-input-state-schema+
                #:+title-projection-definition+
                #:+title-input-projection-definition+
                #:truncate-title-utf8
                #:normalize-session-title
                #:fallback-session-title
                #:fold-session-title
                #:session-title-provider-id
                #:session-title-provider-identity
                #:session-title-provider-automatic
                #:session-title-provider-generate
                #:make-session-title-provider
                #:session-title-request-session
                #:session-title-request-messages
                #:session-title-request-route
                #:session-title-request-signal
                #:session-title-result-title
                #:session-title-result-message-seqs
                #:session-title-result-model
                #:session-title-snapshot-p
                #:session-title-snapshot-title
                #:session-title-snapshot-message-seqs
                #:session-title-snapshot-source
                #:session-title-snapshot-event-seq
                #:session-title-snapshot-updated-at
                #:session-title-source-kind
                #:session-title-source-provider
                #:session-title-source-model
                #:session-title-service
                #:make-session-title-service
                #:session-title-service-context
                #:session-title-service-store
                #:session-title-service-projections
                #:session-title-service-on
                #:session-title-service-on-prepend
                #:session-title-service-warn
                #:session-title-service-agents
                #:session-title-service-configuration
                #:session-title-get
                #:session-title-rename
                #:session-title-refresh
                #:session-title-register
                #:resolve-session-title-config
                #:session-title-error
                #:session-title-error-code
                #:session-title-invalid-error)
  (:import-from #:eikonal.harness.native.host
                #:host-service
                #:listener-capability)
  (:import-from #:host
                #:make-context
                #:context-get
                #:context-on
                #:context-logger
                #:fiber-state
                #:fiber-await
                #:logger-warn
                #:+log-warn+
                #:message-args)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-store
                #:session-store-create
                #:session-store-fork
                #:session-store-get
                #:session-id
                #:session-append
                #:session-events
                #:session-derive-messages
                #:event-type
                #:event-data
                #:event-seq)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-register
                #:session-projection-registry-state-of
                #:session-projection-registry-snapshot
                #:json-object-field)
  (:import-from #:eikonal.harness.native.agent
                #:+turn-boundary-projection-definition+)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:llm-runtime
                #:llm-stream
                #:mark-agent-loop-request)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:export #:run-tests))
