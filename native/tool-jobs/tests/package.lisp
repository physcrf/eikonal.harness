;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session factory, the agent
;;;; registry and its scoped dispatcher, the tool registry, the prompt registry,
;;;; the job registry and its snapshot vocabulary, the scope chain, and the JSON
;;;; readers.  The Inbox stub is the one standing test-support fixture, because a
;;;; live agent needs an Inbox even when a case never touches its queue.  The
;;;; native job controls are mounted through the compat bridge's
;;;; NATIVE-CONTEXT-PLUGIN, so the fixture constructs the service itself and hands
;;;; it the instances it reads.

(defpackage #:eikonal.harness.native.tool-jobs/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.tool-jobs
                #:+tool-jobs-name+
                #:+tool-jobs-inject+
                #:+config-schema+
                #:+default-wait-timeout+
                #:+default-max-wait-timeout+
                #:+default-max-consecutive-wakes+
                #:+public-job-statuses+
                #:resolve-tool-jobs-config
                #:register-tool-jobs
                #:status-line
                #:public-job
                #:fit-with-suffix
                #:fit-completion-notice
                #:validate-job-id
                #:present-job-call
                #:make-tool-jobs-service
                #:tool-jobs-error
                #:tool-jobs-error-code
                #:invalid-job-id-error)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-on
                #:fiber-state
                #:fiber-await
                #:fiber-dispose
                #:fiber-ctx
                #:logger-service-add-exporter
                #:make-exporter
                #:+log-warn+
                #:message-args)
  (:import-from #:eikonal.harness.native.session
                #:session-append
                #:session-create
                #:session-id)
  (:import-from #:eikonal.harness.native.agent
                #:inbox-append)
  (:import-from #:eikonal.harness.native.llm
                #:encode-message
                #:create-user-message)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-registry
                #:agent-id
                #:agent-ctx
                #:agent-session
                #:agent-inbox
                #:agent-inject
                #:agent-followup
                #:agent-status
                #:agent-registry-register
                #:agent-registry-get
                #:emit-agent-event)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-execute
                #:tool-runtime-get)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt)
  (:import-from #:eikonal.harness.native.jobs
                #:+jobs-service-name+
                #:job-registry-start
                #:job-registry-list
                #:job-registry-get
                #:job-registry-read
                #:job-read-text
                #:make-job-completion
                #:job-completion-settle
                #:job-snapshot-id
                #:job-snapshot-kind
                #:job-snapshot-label
                #:job-snapshot-status
                #:job-snapshot-detail
                #:job-snapshot-reported
                #:job-snapshot-output-limit-bytes)
  (:import-from #:eikonal.harness.native.jobs-local
                #:local-job-registry
                #:make-local-job-registry
                #:local-job-registry-wait-resolver-count)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-of
                #:scope-dispose)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:create-inbox-stub)
  (:export #:run-tests)
  (:import-from #:eikonal.harness.core.tools
                #:execution-arguments
                #:execution-name))
