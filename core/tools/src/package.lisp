;;;; package.lisp --- package definition
;;;;
;;;; The system name is the upstream package path, so this is DSH.CORE.TOOLS for
;;;; `packages/core/tools'.  Its files land batch by batch: the schema layer
;;;; (JSON-SCHEMA, SCHEMA, TS-TYPES, PY-TYPES) first, then the runtime (INDEX),
;;;; the PTC bridge and the registry it belongs to, and the fixture factory
;;;; (TESTING).
;;;;
;;;; Most of what used to be a package prefix is imported rather than qualified,
;;;; because this layer sits on those seams rather than merely mentioning them: it
;;;; extends the harness error base, builds on the scope layer store, registers
;;;; against the prompt registry, and drives the five capability services.
;;;; `CORDIS' and `SCHEMASTERY' stay qualified: what this file reaches for is the
;;;; framework itself, which reads better spelled out at the few sites that use
;;;; it than imported wholesale.

(defpackage #:dsh.core.tools
  (:use #:cl)
  (:import-from #:dsh.llm.llm
                #:harness-error
                #:harness-error-code
                #:harness-error-message
                #:harness-error-cause
                #:create-user-message
                #:content-block-type
                #:content-block-text)
  (:import-from #:dsh.util.values
                #:is-json-value
                #:assert-never
                #:snapshot-json-value
                #:deep-freeze)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-object-p
                #:json-object-field
                #:json-stringify)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:abort-signal-abort
                #:abort-signal-listen)
  (:import-from #:dsh.core.scope
                #:scope-of
                #:scope-target
                #:layer-empty-p
                #:make-named-entries
                #:named-entries-insert
                #:named-entries-entries
                #:named-entries-empty-p
                #:make-anonymous-entries
                #:anonymous-entries-append
                #:anonymous-entries-values
                #:anonymous-entries-empty-p
                #:make-scoped-layers
                #:scoped-layers-global
                #:scoped-layers-peek
                #:scoped-layers-chain-layers
                #:scoped-layers-effect)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-section
                #:system-prompt-tools
                #:system-prompt-get-section-order)
  (:import-from #:dsh.core.session
                #:session-append
                #:session-header
                #:session-header-cwd)
  (:import-from #:dsh.core.agent
                #:agent-ctx
                #:agent-session)
  (:import-from #:dsh.session.working-directory
                #:+working-directory-service-name+
                #:working-directory-service-ensure)
  (:import-from #:dsh.sandbox.sandbox
                #:+escalation-targets+
                #:validate-escalation-args
                #:approve-escalation
                #:escalation-approver
                #:escalation-approver-request)
  (:import-from #:dsh.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy-resolve)
  (:import-from #:dsh.ptc-runtime.ptc-runtime
                #:+ptc-runtime-service-name+
                #:ptc-runtime-language
                #:ptc-runtime-program-format
                #:ptc-runtime-execution-instructions
                #:ptc-runtime-sandbox-mode
                #:ptc-runtime-timeout
                #:ptc-runtime-resolve
                #:ptc-runtime-run)
  (:import-from #:dsh.interaction.user-approval
                #:+approval-service-name+
                #:approval-service-request)
  (:export
   ;; errors.lisp --- the refusals this module authors itself
   #:tools-error
   #:tools-error-code
   #:tool-result-not-lossless-error
   #:execution-arguments-not-lossless-error
   #:max-parallel-sub-calls-error
   #:sdk-renderer-missing-error
   #:sdk-renderer-missing-error-language
   #:ptc-runtime-missing-error
   #:ptc-runtime-missing-error-mode
   #:unsupported-runtime-language-error
   #:unsupported-runtime-language-error-table
   #:unsupported-runtime-language-error-language
   #:unsupported-runtime-language-error-known
   #:sandbox-policy-missing-error
   #:not-lossless-before-projection-error
   #:not-lossless-before-projection-error-name
   #:not-lossless-before-projection-error-subject
   #:not-lossless-before-projection-error-projection
   #:tool-output-declaration-error
   #:tool-output-declaration-error-name
   #:tool-timeout-not-finite-error
   #:tool-timeout-not-finite-error-name
   #:reserved-tool-name-error
   #:reserved-tool-name-error-name
   #:present-as-unscoped-error
   #:present-as-conflict-error
   #:present-as-conflict-error-mode
   #:present-as-conflict-error-existing
   #:restrict-unscoped-error
   #:restrict-empty-filter-error
   #:restrict-reserved-name-error
   #:restrict-reserved-name-error-name
   #:restrict-unknown-global-tools-error
   #:restrict-unknown-global-tools-error-unknown
   #:restrict-unknown-global-tools-error-known
   #:missing-cancellation-state-error
   #:unprepared-execution-error
   #:post-execute-replaces-both-error
   #:post-execute-replaces-failed-value-error
   #:tool-arguments-not-lossless-error
   #:tool-arguments-not-detachable-error
   #:run-over-not-dispatched-error
   #:run-over-not-dispatched-error-reason
   #:run-over-not-dispatched-error-name
   #:run-over-result-discarded-error
   #:run-over-result-discarded-error-reason
   #:run-over-result-discarded-error-name
   #:description-invalid-error
   #:timeout-unsupported-error
   #:timeout-invalid-error
   #:sandbox-permissions-unsupported-error
   #:define-tool-timeout-error
   #:define-tool-timeout-error-name
   ;; json-schema.lisp --- the enforced raw JSON Schema subset
   #:json-schema-error
   #:json-schema-error-violations
   #:make-json-schema-error
   #:+unsupported-schema-code+
   #:is-json-schema-record
   #:is-plain-json-array
   #:assert-supported-json-schema
   #:assert-object-json-schema
   #:validate-json-schema-value
   ;; schema.lisp --- the author-facing schema DSL, and the definition builder
   #:value-schema-spec-to-json-schema
   #:parameter-schema-spec-to-json-schema
   #:tool-args-error
   #:tool-args-error-violations
   #:make-tool-args-error
   #:+invalid-args-code+
   #:validate-args
   #:define-tool
   ;; ts-types.lisp --- the TypeScript SDK projection
   #:json-schema-to-ts
   #:render-tools-sdk
   ;; py-types.lisp --- the Python SDK projection
   #:json-schema-to-py
   #:render-tools-sdk-py
   ;; index.lisp --- the registry, its pipeline, and the PTC bridge
   #:tool-runtime
   #:+tool-runtime-service-name+
   #:+run-code-name+
   #:+tool-presentation-modes+
   #:+ptc-sdk-languages+
   #:+tool-execution-modes+
   #:+tool-aborted+
   #:+tool-aborted-before-dispatch+
   #:+unknown-tool-code+
   #:+invalid-tool-output-code+
   #:+code-run-failed-code+
   #:tool-not-found-error
   #:make-tool-not-found-error
   #:tool-output-error
   #:tool-output-error-violations
   #:make-tool-output-error
   #:code-run-failed-error
   #:make-code-run-failed-error
   #:tool-runtime-scheduler
   #:tool-runtime-execute
   #:tool-runtime-register
   #:tool-runtime-restrict
   #:tool-runtime-guard
   #:tool-runtime-get
   #:tool-runtime-schemas
   #:tool-runtime-execution-mode
   #:tool-runtime-present-as
   #:tool-aborted-result
   #:tool-aborted-before-dispatch-result
   #:render-value
   #:create-run-code-tool
   #:define-content-tool-fixture))