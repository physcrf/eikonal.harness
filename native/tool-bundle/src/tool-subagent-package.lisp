;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with five source files: `index.ts' carries the
;;;; delegation tool and its plugin, `model-selection.ts' the child LLM route
;;;; resolution, `model-selection-state.ts' the durable per-session policy, and
;;;; `list-models.ts' / `model-selection-settings.ts' the model-selection-enabled
;;;; half.  A Common Lisp package has no subpath exports, so everything this
;;;; module publishes is exported from here.  `invariant.ts' is not ported, which
;;;; is this checkout's convention for the `@deepseek-ai/dsh-invariants'
;;;; companions.
;;;;
;;;; The model-selection-enabled half is `list-models.lisp' (the discovery tool)
;;;; and `model-selection-settings.lisp' (the Host preference service): a
;;;; composition that states `modelSelection' must also mount that service
;;;; in its Host scope, and one that states it without the service is refused at
;;;; load.  The policy plumbing — the durable projection, the request resolution,
;;;; and the route preflight — is what both halves share.
;;;;
;;;; `HOST' stays qualified: what the files reach for is the framework itself,
;;;; which reads better spelled out at the few sites that use it than imported
;;;; wholesale.

(defpackage #:eikonal.harness.native.tool-subagent
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-array
    #:schema-boolean
    #:schema-const
    #:schema-default
    #:schema-max
    #:schema-min
    #:schema-natural
    #:schema-number
    #:schema-object
    #:schema-required
    #:schema-step
    #:schema-string
    #:schema-union
    #:schema-validate)
  (:import-from #:eikonal.harness.native.agent-preset-registry
                #:agent-preset-registry-document)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-ctx
                #:agent-id
                #:agent-options-model
                #:agent-options-provider
                #:agent-options-reasoning-effort
                #:agent-registry-list
                #:agent-session)
  (:import-from #:eikonal.harness.core.scope
                #:scope-chain-of
                #:scope-of)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session
                #:session-append
                #:session-at
                #:session-first-live-seq
                #:session-header
                #:session-header-origin
                #:session-header-parent-session
                #:session-store-get
                #:event-data
                #:event-type
                #:model-selection-policy-event-allowed-models)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:json-object-field
                #:tool-runtime-get
                #:tool-runtime-register
                #:tool-argument-raw
                #:tool-definition-plist)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-get-section-order
                #:system-prompt-section)
  (:import-from #:eikonal.harness.native.llm
                #:content-block-text
                #:content-block-type
                #:llm
                #:llm-list-models
                #:llm-list-providers
                #:llm-resolve-call-config
                #:llm-resolve-model-info)
  (:import-from #:eikonal.harness.native.jobs
                #:+jobs-service-name+
                #:job-completion-await
                #:job-completion-settle
                #:job-registry-start
                #:make-job-completion)
  (:import-from #:eikonal.harness.native.settings
                #:settings
                #:settings-install-section)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry-register
                #:session-projection-registry-state-of
                #:projection-handle-dispose
                #:projection-handle-state-of)
  (:import-from #:eikonal.harness.native.subagent
                #:+subagents-service-name+
                #:subagent-services-agents
                #:subagent-services-jobs
                #:subagent-services-llm
                #:subagent-services-projections
                #:subagent-services-sessions
                #:assert-subagent-max-depth
                #:parent-agent-options-for-delegation
                #:settle-run
                #:subagent-capabilities-agent-options-p
                #:subagent-capabilities-agent-preset-p
                #:subagent-capabilities-depth-limit-p
                #:subagent-provider-agent-route-defaults
                #:subagent-provider-capabilities
                #:subagent-provider-inherits-parent-context-p
                #:subagent-provider-name
                #:subagent-provider-prepare-continuable
                #:subagent-result-diagnostic
                #:subagent-result-diagnostic-p
                #:subagent-result-output
                #:subagent-result-stop-reason
                #:subagent-run-dispose
                #:subagent-run-result
                #:subagent-run-run-id
                #:subagent-runtime-get-provider
                #:subagent-runtime-resolve-max-depth
                #:subagent-runtime-start
                #:subagent-runtime-start-continuable)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:make-abort-signal)
  (:export
   ;; the config schema and its defaults
   #:+default-tool-name+
   #:tool-subagent-config
   #:make-tool-subagent-config
   #:tool-subagent-config-provider
   #:tool-subagent-config-tool-name
   #:tool-subagent-config-model-selection
   #:tool-subagent-config-enable-run-in-background
   #:tool-subagent-config-background-mode
   #:tool-subagent-config-agent-options
   #:tool-subagent-config-agent-preset
   #:tool-subagent-config-allowed-agent-presets
   #:tool-subagent-config-max-depth
   #:resolve-tool-subagent-config

   ;; model-selection.ts
   #:make-allowed-model-route
   #:allowed-model-route-provider
   #:allowed-model-route-model
   #:+allowed-model-route-schema+
   #:model-route-key
   #:assert-allowed-model-routes
   #:has-delegation-model-request
   #:requested-agent-options
   #:assert-allowed-model-selection
   #:has-configured-llm-selection
   #:preflight-child-llm-route

   ;; model-selection-state.ts
   #:+model-selection-policy-key+
   #:subagent-model-selection-projection-definition
   #:subagent-model-selection-policy
   #:record-subagent-model-selection

   ;; list-models.ts
   #:+list-subagent-models-name+
   #:register-list-subagent-models

   ;; model-selection-settings.ts
   #:+subagent-model-selection-namespace+
   #:+subagent-model-selection-service-name+
   #:subagent-model-selection-preference-config
   #:make-subagent-model-selection-preference-config
   #:subagent-model-selection-preference-config-enabled
   #:subagent-model-selection-preference-config-allowed-models
   #:subagent-model-selection-config
   #:subagent-model-selection-current
   #:validate-subagent-model-selection

   ;; index.ts
   #:subagent-tool-definition
   #:settle-foreground-run
   #:apply-tool-subagent
   #:tool-name
   ;; the native service
   #:tool-subagent-service
   #:make-tool-subagent-service
   #:tool-subagent-service-context
   #:tool-subagent-service-subagents
   #:tool-subagent-service-tools
   #:tool-subagent-service-prompts
   #:tool-subagent-service-services
   #:tool-subagent-service-settings
   #:tool-subagent-service-configuration
   ;; model-selection-settings.ts: the native service
   #:subagent-model-selection-config
   #:make-subagent-model-selection-config
   #:subagent-model-selection-config-context
   #:subagent-model-selection-config-settings
   #:subagent-model-selection-config-configuration
   #:subagent-model-selection-config-source
   #:subagent-model-selection-config-entry)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-signal))
