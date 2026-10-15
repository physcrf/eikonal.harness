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
;;;; The model-selection-enabled half is not ported yet: `backgroundMode' is the
;;;; shipped `one-shot' default and `modelSelectionSettings' is refused at load
;;;; with the reason.  See the index file header.  What IS ported of that half is
;;;; its policy plumbing — the durable projection, the request resolution, and the
;;;; route preflight — because the default definition consults all three.
;;;;
;;;; `CORDIS' stays qualified: what the files reach for is the framework itself,
;;;; which reads better spelled out at the few sites that use it than imported
;;;; wholesale.

(defpackage #:dsh.subagent.tool-subagent
  (:use #:cl)
  (:import-from #:dsh.core.agent
                #:agent-options-model
                #:agent-options-provider
                #:agent-options-reasoning-effort)
  (:import-from #:dsh.core.session
                #:session
                #:session-append
                #:event-data
                #:event-type)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:json-object-field
                #:tool-runtime-get
                #:tool-runtime-register)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-get-section-order
                #:system-prompt-section)
  (:import-from #:dsh.llm.llm
                #:content-block-text
                #:content-block-type
                #:llm
                #:llm-resolve-call-config)
  (:import-from #:dsh.jobs.jobs
                #:+jobs-service-name+
                #:job-completion-await
                #:job-completion-settle
                #:job-registry-start
                #:make-job-completion)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry-register
                #:session-projection-registry-state-of)
  (:import-from #:dsh.subagent.subagent
                #:+subagents-service-name+
                #:assert-subagent-max-depth
                #:parent-agent-options-for-delegation
                #:settle-run
                #:subagent-capabilities-agent-options-p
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
  (:import-from #:dsh.util.timeout
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:make-abort-signal)
  (:export
   ;; the config schema and its defaults
   #:+default-tool-name+
   #:+config-schema+
   #:validate-config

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

   ;; index.ts
   #:subagent-tool-definition
   #:apply-tool-subagent))
