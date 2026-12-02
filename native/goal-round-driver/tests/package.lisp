;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session store, the
;;;; projection registry, the agent registry and its live agents and dispatcher,
;;;; the loop, the goal service, the llm seam's adapter and message builders, the
;;;; JSON value walk, and the shared mounting harness.
;;;;
;;;; Three names come from the native bridge because the fixture mounts the
;;;; native service through it: NATIVE-CONTEXT-PLUGIN, the LISTENER-CAPABILITY
;;;; the service is constructed with, and HOST-SERVICE, which resolves the
;;;; dependencies the surrounding cordis tree provides.  The remaining Cordis
;;;; imports are observers the cases install beside the driver and the logger's
;;;; exporter machinery for the one case that reads a warning.

(defpackage #:eikonal.harness.native.goal-round-driver/tests
  (:use #:cl)
  (:import-from #:fiveam
                #:def-suite
                #:in-suite
                #:test
                #:is
                #:results-status
                #:explain!)
  (:import-from #:eikonal.harness.native.goal-round-driver
                #:render-goal-round-prompt
                #:make-goal-round-driver-service)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:listener-capability
                #:native-context-plugin)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-on
                #:fiber-state
                #:fiber-await
                #:context-logger
                #:logger-service-add-exporter
                #:make-exporter
                #:message-args
                #:+log-warn+)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-store
                #:session-id
                #:session-events
                #:event-type
                #:event-data
                #:session-store-flush)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-session
                #:agent-inbox
                #:agent-status
                #:agent-followup
                #:agent-cancel
                #:agent-steer
                #:agent-when-idle
                #:agent-registry
                #:agent-registry-get
                #:agent-registry-list
                #:agent-registry-without-initiator
                #:agent-registry-current-initiator
                #:agent-events
                #:agent-dispatch-emit
                #:inbox-next-turn
                #:inbox-next-step
                #:inbox-prepend
                #:inbox-append)
  (:import-from #:eikonal.harness.native.agent-loop
                #:+agent-loop-service-name+
                #:agent-loop-service
                #:agent-loop-create
                #:inbox-claim)
  (:import-from #:eikonal.harness.native.goal
                #:+goal-service-name+
                #:goal-service
                #:goal-service-get
                #:goal-service-create
                #:goal-service-resume
                #:goal-service-pause
                #:goal-service-edit
                #:goal-service-disarm
                #:goal-service-block
                #:goal-service-complete
                #:goal-service-clear)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry)
  (:import-from #:eikonal.harness.native.llm
                #:llm-adapter
                #:adapter-stream
                #:llm-register-adapter
                #:make-llm-error
                #:create-user-message
                #:message-id
                #:message-content
                #:message-source)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:harness.create)
  (:export #:run-tests))
