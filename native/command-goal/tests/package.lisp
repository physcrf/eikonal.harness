;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session store, the command
;;;; registry, the projection registry, the agent registry, the goal service, the
;;;; attachment store the executor admits through, the JSON reader, and the abort
;;;; signal the platform would have given the original.

(defpackage #:eikonal.harness.native.command-goal/tests
  (:use #:cl)
  (:import-from #:eikonal.harness.native.llm
                #:message-content #:message-source)
  (:import-from #:fiveam
                #:def-suite
                #:in-suite
                #:test
                #:is
                #:results-status
                #:explain!)
  (:import-from #:eikonal.harness.native.command-goal
                #:+command-goal-name+
                #:+command-goal-inject+
                #:+goal-usage+
                #:command-goal)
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
                #:session-id
                #:session-events
                #:event-type
                #:session-store-create)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-registry
                #:inbox
                #:agent-id
                #:agent-session
                #:agent-followup
                #:agent-registry-register)
  (:import-from #:eikonal.harness.native.goal
                #:+goal-service-name+
                #:goal-service
                #:goal-service-get
                #:goal-service-create
                #:goal-service-pause
                #:goal-service-resume
                #:goal-service-complete
                #:goal-service-block
                #:goal-service-disarm)
  (:import-from #:eikonal.harness.native.commands
                #:+commands-service-name+
                #:command-runtime-service
                #:command-runtime-list
                #:command-runtime-find
                #:command-runtime-execute
                #:command-runtime-register-file-receipt-resolver)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry)
  (:import-from #:eikonal.harness.native.attachment
                #:+attachments-service-name+
                #:attachment-store
                #:attachment-store-image-limits
                #:attachment-store-validate-image
                #:attachment-store-save-image
                #:save-image-attachment-media-type
                #:save-image-attachment-name)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))
