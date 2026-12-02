;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the tool registry, the prompt
;;;; registry, the projection registry, the agent-loop fold the controller reads,
;;;; the agent seam, the session log, the message builder, the temporary abort
;;;; signal, and the JSON field reader.

(defpackage #:eikonal.harness.native.plan-mode/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.plan-mode
                #:+plan-mode-service-name+
                #:+exit-plan-mode-name+
                #:+plan-policy-section-name+
                #:+plan-projection-definition+
                #:+plan-state-schema+
                #:+plan-view-schema+
                #:+exit-plan-mode-output-schema+
                #:resolve-config
                #:plan-mode-controller
                #:make-plan-mode-controller
                #:plan-mode-controller-section
                #:plan-mode-controller-get
                #:plan-mode-controller-set
                #:first-heading
                #:plan-mode-error
                #:plan-mode-error-code
                #:plan-mode-config-string-error
                #:plan-mode-config-blank-error
                #:plan-mode-config-unknown-key-error
                #:plan-mode-config-unknown-key-error-keys
                #:plan-mode-projection-missing-error
                #:plan-mode-projection-missing-error-projection
                #:exit-plan-mode-agent-required-error
                #:exit-plan-mode-inactive-error
                #:exit-plan-mode-plan-shape-error
                #:plan-review-unavailable-error)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-on
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:define-content-tool-fixture
                #:tool-runtime-register
                #:tool-runtime-get
                #:tool-runtime-schemas
                #:tool-runtime-resolve
                #:resolved-tool-set-view
                #:make-native-tool-executor
                #:tool-runtime-set-executor
                #:resolved-tool-set-dispose
                #:tool-runtime-execute)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-session
                #:agent-inject
                #:agent-events
                #:agent-dispatch-waterfall)
  (:import-from #:eikonal.harness.core.session
                #:+session-format-version+
                #:session-create
                #:session-id
                #:session-append
                #:session-events
                #:event-type
                #:event-data
                #:event-seq)
  (:import-from #:eikonal.harness.native.agent
                #:+turn-boundary-projection-definition+
                #:agent-registry)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-register
                #:session-projection-registry-state-of
                #:session-projection-registry-snapshot
                #:projection-definition-init
                #:projection-definition-apply)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))
