;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its readers, its payload
;;;; constructors, and its condition families are resolved by the names a
;;;; consumer would read.
;;;;
;;;; DSH.CORE.AGENT is imported from rather than used: these cases need the live
;;;; agent class, its identity, and its session, and USE would adopt the whole
;;;; agent vocabulary into this namespace.  DSH.JOBS.JOBS supplies the completion
;;;; that stands in for the original's promise, DSH.SESSION.SESSION-PROJECTION
;;;; the registry the runtime registers its units with, and DSH.UTIL.TIMEOUT the
;;;; abort signal the platform would have given the original.

(defpackage #:dsh.subagent.subagent/tests
  (:use #:cl #:fiveam #:cordis
        #:dsh.subagent.subagent
        #:dsh.core.session)
  (:import-from #:dsh.core.agent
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
  (:import-from #:dsh.core.scope
                #:carrier-key-of
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:dsh.jobs.jobs
                #:make-job-completion
                #:job-completion-settle
                #:job-completion-fail
                #:job-completion-await)
  (:import-from #:dsh.session.session-projection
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
  (:import-from #:dsh.util.values
                #:snapshot-json-value)
  (:import-from #:dsh.llm.llm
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
  (:import-from #:dsh.util.chunked-list
                #:+chunk-capacity+)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:dsh.util.crypto
                #:random-uuid)
  (:import-from #:dsh.util.home-paths
                #:normalize-path)
  (:import-from #:dsh.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:import-from #:dsh.attachment.attachment
                #:+attachments-service-name+
                #:attachment-error
                #:attachment-store-admit-prompt-content)
  (:import-from #:dsh.test-support.agent-loop-testkit
                #:harness-create
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness)
  (:import-from #:dsh.session.session-persistence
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
  (:import-from #:dsh.session.session-persistence-jsonl
                #:jsonl-session-persistence)
  (:import-from #:dsh.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy
                #:sandbox-policy-override-of
                #:set-sandbox-mode)
  (:import-from #:dsh.interaction.user-approval
                #:+approval-service-name+
                #:approval-service
                #:approval-service-override-of)
  (:import-from #:dsh.core.agent-loop
                #:+agent-loop-service-name+
                #:agent-loop-create
                #:agent-loop-service)
  (:import-from #:dsh.settings.settings
                #:settings
                #:settings-describe
                #:settings-provider-load
                #:settings-provider-persist
                #:settings-provider-writable-p
                #:settings-replace
                #:settings-update)
  (:export #:run-tests))
