;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its readers, its payload
;;;; constructors, and its condition families are resolved by the names a
;;;; consumer would read.
;;;;
;;;; EIKONAL.HARNESS.CORE.AGENT is imported from rather than used: these cases need the live
;;;; agent class, its identity, and its session, and USE would adopt the whole
;;;; agent vocabulary into this namespace.  EIKONAL.HARNESS.NATIVE.JOBS supplies the completion
;;;; that stands in for the original's promise, EIKONAL.HARNESS.SESSION.SESSION-PROJECTION
;;;; the registry the runtime registers its units with, and EIKONAL.HARNESS.UTIL.TIMEOUT the
;;;; abort signal the platform would have given the original.

(defpackage #:eikonal.harness.native.subagent/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.subagent
        #:eikonal.harness.native.session)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-cancel
                #:agent-ctx
                #:agent-followup
                #:agent-id
                #:agent-inbox
                #:agent-inject
                #:agent-options
                #:agent-options-model
                #:agent-options-provider
                #:agent-options-reasoning-effort
                #:agent-registry
                #:agent-registry-create
                #:agent-registry-enter
                #:agent-registry-get
                #:agent-registry-is-owned-by
                #:agent-registry-list
                #:agent-registry-announce
                #:agent-registry-resume
                #:agent-registry-roots
                #:agent-run-maintenance
                #:agent-session
                #:agent-status
                #:agent-steer
                #:agent-when-idle
                #:inbox-next-step
                #:inbox-next-turn
                #:inbox-remove
                #:+agents-service-name+)
  (:import-from #:eikonal.harness.core.scope
                #:carrier-key-of
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.native.jobs
                #:make-job-completion
                #:job-completion-settle
                #:job-completion-fail
                #:job-completion-await)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:projection-definition-apply
                #:projection-definition-init
                #:projection-definition-state-schema
                #:projection-definition-wire-view
                #:session-projection-registry
                #:session-projection-registry-on-changed
                #:session-projection-registry-register
                #:session-projection-registry-restore
                #:session-projection-registry-snapshot
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value)
  (:import-from #:eikonal.harness.native.llm
                #:adapter-resolve-model
                #:adapter-stream
                #:content-block-text
                #:content-block-type
                #:content-has-image
                #:create-user-message
                #:llm-adapter
                #:llm-register-adapter
                #:llm-resolve-model-info
                #:message-content
                #:message-id
                #:message-role
                #:message-source)
  (:import-from #:eikonal.harness.util.chunked-list
                #:+chunk-capacity+)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:import-from #:eikonal.harness.util.home-paths
                #:normalize-path)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:import-from #:eikonal.harness.native.attachment
                #:+attachments-service-name+
                #:attachment-error
                #:attachment-store-admit-prompt-content)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:harness.create
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness)
  (:import-from #:eikonal.harness.native.session-persistence
                #:+session-persistence-service-name+
                #:session-handle-append
                #:session-handle-close
                #:session-handle-flush
                #:session-handle-header
                #:session-handle-inherited-event-count
                #:session-handle-read
                #:session-handle-read-result-event-state
                #:session-handle-read-result-events
                #:session-persistence-create
                #:session-persistence-list
                #:session-persistence-open
                #:session-persistence-snapshot-header)
  (:import-from #:eikonal.harness.native.session-persistence-jsonl
                #:jsonl-session-persistence)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy
                #:sandbox-policy-override-of
                #:set-sandbox-mode)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-service-name+
                #:make-approval-service
                #:approval-service-override-of)
  (:import-from #:eikonal.harness.native.agent-loop
                #:+agent-loop-service-name+
                #:agent-loop-create
                #:agent-loop-service)
  (:import-from #:eikonal.harness.native.settings
                #:settings
                #:settings-describe
                #:settings-provider-load
                #:settings-provider-persist
                #:settings-provider-writable-p
                #:settings-replace
                #:settings-update)
  (:import-from #:eikonal.harness.test-support.subagent-testkit
                #:mount-native-subagent-runtime
                #:collect-subagent-services)
  (:import-from #:eikonal.harness.native.host
                #:make-context
                #:context-fiber
                #:context-get
                #:context-on
                #:context-provide
                #:fiber-dispose
                #:message-args)
  (:export #:run-tests))
