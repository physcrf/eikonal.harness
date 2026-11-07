;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session store, the
;;;; projection registry, the agent registry and its live agents and dispatcher,
;;;; the loop, the goal service, the llm seam's adapter and message builders, the
;;;; JSON value walk, and the shared mounting harness.
;;;;
;;;; Two names come from CORDIS because the cases stub a generic function or
;;;; observe a logger: FIBER-DISPOSE for teardown and SERVICE-ARG-less mounting,
;;;; and the logger's exporter machinery for the one case that reads a warning.

(defpackage #:eikonal.harness.goal.goal-round-driver/tests
  (:use #:cl)
  (:import-from #:fiveam
                #:def-suite
                #:in-suite
                #:test
                #:is
                #:results-status
                #:explain!)
  (:import-from #:eikonal.harness.goal.goal-round-driver
                #:+goal-round-driver-name+
                #:+goal-round-driver-inject+
                #:render-goal-round-prompt
                #:goal-round-driver)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-on
                #:context-inject
                #:fiber-ctx
                #:fiber-state
                #:fiber-await
                #:fiber-dispose
                #:logger-warn
                #:context-logger
                #:logger-service-add-exporter
                #:make-exporter
                #:message-args
                #:+log-warn+)
  (:import-from #:eikonal.harness.core.session
                #:+sessions-service-name+
                #:session-store
                #:session-id
                #:session-events
                #:event-type
                #:event-data
                #:session-store-flush)
  (:import-from #:eikonal.harness.core.agent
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
  (:import-from #:eikonal.harness.core.agent-loop
                #:+agent-loop-service-name+
                #:agent-loop-service
                #:agent-loop-create
                #:inbox-claim)
  (:import-from #:eikonal.harness.goal.goal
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
  (:import-from #:eikonal.harness.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry)
  (:import-from #:eikonal.harness.llm.llm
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
