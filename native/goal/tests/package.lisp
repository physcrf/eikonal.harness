;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session store and log, the
;;;; projection registry, the agent registry and its scoped dispatcher, the
;;;; message builder, and the JSON readers.

(defpackage #:eikonal.harness.native.goal/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.goal
                #:+goal-service-name+
                #:+goal-change-version+
                #:+goal-projection-key+
                #:+default-max-goal-rounds+
                #:+max-safe-integer+
                #:+goal-config-schema+
                #:+goal-projection-definition+
                #:+goal-projection-schema+
                #:+goal-projection-state-schema+
                #:apply-goal-projection
                #:empty-goal-fold-state
                #:decode-goal-change
                #:goal-change-ref
                #:apply-goal-change
                #:apply-goal-event
                #:fold-goal
                #:resolve-config
                #:resolve-max-goal-rounds
                #:goal-service
                #:make-goal-service
                #:goal-service-get
                #:goal-service-disarm
                #:goal-service-create
                #:goal-service-edit
                #:goal-service-pause
                #:goal-service-resume
                #:goal-service-complete
                #:goal-service-block
                #:goal-service-clear
                #:goal-service-remote-export-create
                #:goal-error
                #:goal-error-code
                #:goal-agent-not-live-error
                #:goal-not-found-error
                #:goal-already-exists-error
                #:goal-stale-revision-error
                #:goal-invalid-objective-error
                #:goal-invalid-max-rounds-error
                #:goal-invalid-block-reason-error
                #:goal-invalid-edit-error
                #:goal-invalid-transition-error
                #:goal-fold-error
                #:goal-fold-error-message
                #:goal-replay-failure-error
                #:goal-replay-failure-error-message
                #:goal-projection-missing-error)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-on
                #:fiber-state
                #:fiber-await
                #:fiber-dispose
                #:logger-service-add-exporter
                #:make-exporter
                #:+log-warn+
                #:message-args)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-store
                #:session-create
                #:session-id
                #:session-append
                #:session-events
                #:session-next-seq
                #:session-store-create
                #:session-store-fork
                #:session-header
                #:session-header-parent-session
                #:session-header-is-seeded-p
                #:session-inherited-event-count
                #:session-derive-messages
                #:event-type
                #:event-data
                #:event-seq)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:inbox
                #:agent-id
                #:agent-session
                #:agent-inbox
                #:agent-inject
                #:agent-registry
                #:agent-registry-register
                #:agent-registry-get
                #:agent-events
                #:agent-dispatch-emit
                #:agent-dispatch-serial
                #:inbox-next-step
                #:inbox-next-turn)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-state-of
                #:session-projection-registry-snapshot
                #:projection-definition-state-schema
                #:projection-definition-init
                #:projection-definition-apply
                #:json-object-field)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:harness-error-registrations
                #:harness-error-registration-name
                #:harness-error-registration-code
                #:harness-error-registration-abstract)
  (:import-from #:eikonal.harness.test-support.goal-testkit
                #:mount-native-goal)
  (:import-from #:eikonal.harness.native.service
                #:activate
                #:deactivate
                #:service-activation-failed
                #:service-activation-failed-cause)
  (:import-from #:eikonal.harness.native.compat
                #:emitter-capability
                #:listener-capability)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:export #:run-tests))
