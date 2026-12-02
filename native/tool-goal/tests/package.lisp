;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session store and log, the
;;;; projection registry, the agent registry and its scoped dispatcher, the tool
;;;; registry, the prompt registry, the goal service, the turn-boundary
;;;; projection, the message builder, and the JSON readers.

(defpackage #:eikonal.harness.native.tool-goal/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.tool-goal
                #:+tool-goal-name+
                #:+tool-goal-inject+
                #:+tool-goal-config-schema+
                #:+default-blocked-after-consecutive-rounds+
                #:resolve-tool-goal-config
                #:goal-tool-guidance
                #:register-tool-goal
                #:goal-ref
                #:goal-value
                #:goal-tool-execution
                #:require-direct-human
                #:completion-authority
                #:render-wrapup-context
                #:tool-goal
                #:goal-tool-error
                #:goal-tool-error-code)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:fiber-state
                #:fiber-await
                #:fiber-dispose
                #:lookup-plugin
                #:plugin-spec-name
                #:plugin-spec-inject
                #:plugin-spec-callback)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-store
                #:session-create
                #:session-id
                #:session-append
                #:session-events
                #:session-store-create
                #:session-store-fork
                #:event-type
                #:event-data
                #:event-seq)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-registry
                #:agent
                #:inbox
                #:agent-id
                #:agent-session
                #:agent-inbox
                #:agent-inject
                #:agent-status
                #:inbox-append
                #:inbox-splice
                #:agent-registry-register
                #:agent-registry-enter
                #:agent-registry-announce
                #:agent-registry-roots
                #:agent-registry-with-initiator
                #:agent-events
                #:agent-dispatch-serial)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-execute
                #:tool-runtime-get
                #:tool-runtime-execution-mode
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.native.agent
                #:+turn-boundary-projection-definition+)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.native.goal
                #:+goal-service-name+
                #:goal-service
                #:goal-service-get
                #:goal-service-create
                #:goal-service-resume
                #:goal-service-disarm)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:message-content
                #:message-source)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:create-inbox-stub)
  (:export #:run-tests))
