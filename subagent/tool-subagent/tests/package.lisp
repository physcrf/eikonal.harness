;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and the seams it drives.  The
;;;; subagent runtime is a placeholder context entry whose operations are replaced
;;;; through their own function cells — the boundary the tool itself reaches for —
;;;; so a case observes exactly what the tool asked the seam to do without
;;;; mounting a provider; the tool registry, prompt registry, session-projection
;;;; registry, and job registry are the real ones, because their behavior is part
;;;; of what a case asserts.

(defpackage #:eikonal.harness.subagent.tool-subagent/tests
  (:use #:cl #:fiveam)
  (:import-from #:cordis
                #:context-emit
                #:context-inject
                #:context-get
                #:context-on
                #:context-plugin
                #:context-provide
                #:fiber-await
                #:fiber-dispose
                #:fiber-state
                #:make-context)
  (:import-from #:eikonal.harness.core.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-options
                #:agent-registry-register
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:+session-format-version+
                #:event-data
                #:event-type
                #:session-append
                #:session-create
                #:session-events)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.core.tools
                #:+empty-object+
                #:+tool-runtime-service-name+
                #:json-object-field
                #:tool-runtime-get)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-of)
  (:import-from #:eikonal.harness.llm.llm
                #:llm
                #:llm-list-models
                #:llm-list-providers
                #:llm-resolve-model-info)
  (:import-from #:eikonal.harness.settings.settings
                #:settings
                #:settings-provider-load
                #:settings-provider-writable-p)
  (:import-from #:eikonal.harness.jobs.jobs-local
                #:local-job-registry)
  (:import-from #:eikonal.harness.jobs.tool-jobs
                #:tool-jobs)
  (:import-from #:eikonal.harness.jobs.jobs
                #:+jobs-service-name+
                #:job-completion-fail
                #:job-completion-settle
                #:job-registry-get
                #:job-registry-wait
                #:job-snapshot-status
                #:make-job-completion)
  (:import-from #:eikonal.harness.session.session-projection
                #:+session-projections-service-name+
                #:projection-definition-apply
                #:projection-definition-init
                #:session-projection-registry-register
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.preset.agent-preset-registry
                #:make-agent-preset-policy
                #:make-agent-preset-registry
                #:agent-preset-registry-register)
  (:import-from #:eikonal.harness.subagent.subagent
                #:+subagents-service-name+
                #:make-subagent-capabilities
                #:make-subagent-provider
                #:make-subagent-result
                #:make-subagent-run
                #:subagent-provider-name
                #:subagent-result-output
                #:subagent-run-result
                #:subagent-runtime-get-provider
                #:subagent-runtime-resolve-max-depth
                #:subagent-runtime-start
                #:subagent-runtime-start-continuable)
  (:import-from #:eikonal.harness.subagent.tool-subagent
                #:delegation-request
                #:make-subagent-preset-selection
                #:subagent-preset-selection-configured-p
                #:subagent-preset-selection-choices
                #:subagent-preset-selection-description
                #:subagent-preset-selection-descriptions
                #:subagent-preset-selection-validate
                #:subagent-preset-selection-assert-provider
                #:subagent-preset-selection-resolve
                #:+config-schema+
                #:+default-tool-name+
                #:+model-selection-policy-key+
                #:allowed-model-route-model
                #:allowed-model-route-provider
                #:apply-tool-subagent
                #:assert-allowed-model-routes
                #:assert-allowed-model-selection
                #:has-configured-llm-selection
                #:has-delegation-model-request
                #:make-allowed-model-route
                #:model-route-key
                #:preflight-child-llm-route
                #:record-subagent-model-selection
                #:requested-agent-options
                #:+list-subagent-models-name+
                #:+subagent-model-selection-namespace+
                #:+subagent-model-selection-service-name+
                #:register-list-subagent-models
                #:subagent-model-selection-config
                #:subagent-model-selection-current
                #:subagent-model-selection-policy
                #:subagent-model-selection-projection-definition
                #:validate-subagent-model-selection
                #:subagent-tool-definition
                #:tool-name
                #:tool-subagent
                #:validate-config)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
