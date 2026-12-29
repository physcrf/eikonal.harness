# eikonal.harness.native.tools

> 由 `tools/reference.lisp` 从已加载的 image 生成（`do-external-symbols`
> + `sb-introspect` + `sb-mop` + `documentation`）；不要手改。

## EIKONAL.HARNESS.NATIVE.TOOLS

| 种类 | 名字 | 签名 / 槽 | 文档首行 |
| --- | --- | --- | --- |
| variable | `*dispatch-timeout-seconds*` |  | How long one parallel tool group waits without a settled dispatch before it gives up. |
| variable | `*dump-thread-backtraces-on-timeout*` |  | Whether a dispatch timeout dumps every thread's backtrace to `*error-output*'. |
| variable | `*max-approval-retries*` |  | How many times RETRY-APPROVAL may ask again before it answers the last outcome. |
| variable | `*max-tool-retry-attempts*` |  | How many times RETRY-TOOL-CALL may re-run one body before it gives up. |
| variable | `+code-run-failed-code+` |  | Canonical code for a PTC program that did not complete successfully. |
| variable | `+default-max-parallel-tool-calls+` |  | The group cap a deployment gets when it configures none. |
| variable | `+invalid-args-code+` |  | Canonical code for model-generated arguments that do not satisfy the schema. |
| variable | `+invalid-tool-output-code+` |  | Canonical code for a body or policy value that violates its declared output. |
| variable | `+ptc-sdk-languages+` |  | The languages PTC mode ships a presentation for. |
| variable | `+run-code-name+` |  | The model-facing name of the PTC mode tool. |
| variable | `+tool-aborted+` |  | Canonical error code for cancellation after a tool body was invoked. |
| variable | `+tool-aborted-before-dispatch+` |  | Canonical error code for cancellation before a tool body was invoked. |
| variable | `+tool-execution-modes+` |  | The two scheduling modes, as keywords. |
| variable | `+tool-presentation-modes+` |  | Every presentation mode, for option advertisement and runtime validation. |
| variable | `+tool-runtime-service-name+` |  | The name the registry registers under, as a context key. |
| variable | `+unknown-tool-code+` |  | Canonical code for a call naming a tool the caller cannot reach. |
| variable | `+unsupported-schema-code+` |  | Canonical code for a schema outside the enforced subset. |
| function | `abort-tool-call` | (&OPTIONAL (MESSAGE tool call aborted by a recovery handler) (CODE TOOL_RECOVERY_ABORTED)) | End the failed tool call with MESSAGE and CODE, without running the body again. |
| function | `assert-object-json-schema` | (SCHEMA) | Signal JSON-SCHEMA-ERROR unless SCHEMA is supported and has an object root. |
| function | `assert-supported-json-schema` | (SCHEMA) | Signal JSON-SCHEMA-ERROR unless SCHEMA belongs to the enforced subset. |
| function | `call-with-tool-recovery` | (POLICY FUNCTION) | Call FUNCTION with POLICY installed for TOOL-CALL-FAILED / TOOL-APPROVAL-REFUSED. |
| condition | `code-run-failed-error` |  | A `run_code' program that failed — an exception, a budget expiry, an abort, or |
| function | `continue-tool-call` | (VALUE) | Accept VALUE as the failed tool body's answer. |
| function | `create-run-code-tool` | (REGISTRY OPTIONS) | Build the `run_code' tool definition. |
| generic | `decide-approval-recovery` | (POLICY CONDITION) | Answer what to do with a signalled TOOL-APPROVAL-REFUSED. |
| generic | `decide-model-request-recovery` | (POLICY CONDITION &OPTIONAL ATTEMPT) | What to do with a signalled PROVIDER-REQUEST-FAILED. |
| generic | `decide-tool-recovery` | (POLICY CONDITION) | Answer what the turn should do with a signalled TOOL-CALL-FAILED. |
| generic | `decide-turn-budget-recovery` | (POLICY CONDITION &OPTIONAL ATTEMPT) | What to do with a signalled TURN-BUDGET-EXHAUSTED. |
| function | `define-content-tool-fixture` | (OPTIONS) | Define a test fixture whose content blocks are its canonical JSON value. |
| macro | `define-tool` | (FIRST &REST REST) | Define one tool, in the typed shape or the legacy plist shape. |
| condition | `define-tool-retryable-error` |  | `defineTool' was given a `retryable' declaration that is neither T, NIL, nor |
| generic | `define-tool-retryable-error-name` | (CONDITION) |  |
| generic | `define-tool-retryable-error-value` | (CONDITION) |  |
| condition | `define-tool-timeout-error` |  | `defineTool' was given a timeout that is not a positive number. |
| generic | `define-tool-timeout-error-name` | (CONDITION) |  |
| function | `deny-approval` |  | Settle the refused call as denied without asking again. |
| condition | `description-invalid-error` |  | A `run_code' call states no description, or states one that is blank. |
| class | `dispatch-pool` |  | The workers one loop's parallel-safe dispatches run on. |
| function | `dispatch-pool-cancel-group` | (POOL CATEGORY) | Kill every currently-running task on POOL whose category is CATEGORY. |
| function | `dispatch-pool-dispose` | (POOL) | End POOL's workers, and answer NIL. |
| function | `dispatch-pool-open` | (POOL) | Open one group's channel on POOL's kernel. |
| function | `dispatch-pool-receive` | (CHANNEL) | The next settled submission on CHANNEL, as `(KEY :SETTLED . VALUE)' or |
| function | `dispatch-pool-submit` | (POOL CHANNEL KEY THUNK &KEY CATEGORY) | Run THUNK on POOL's workers, reporting its answer against KEY on CHANNEL. |
| function | `dispatch-pool-timeout-seconds` | (POOL) | POOL's current dispatch timeout in seconds; the global default when POOL is NIL. |
| function | `dispatch-pool-try-receive` | (CHANNEL &OPTIONAL (TIMEOUT *DISPATCH-TIMEOUT-SECONDS*)) | One bounded receive on CHANNEL: (VALUES REPORT T), or (VALUES NIL NIL) on TIMEOUT. |
| condition | `dispatch-timeout-error` |  | A parallel tool group waited past its bound for a settled dispatch, so a tool |
| generic | `dispatch-timeout-error-call-ids` | (CONDITION) |  |
| generic | `dispatch-timeout-error-seconds` | (CONDITION) |  |
| function | `dump-all-thread-backtraces` |  | Best-effort: print every live thread's backtrace to `*error-output*'. |
| function | `execute-tool-batch` | (CTX TURN STEP TOOL-CALLS SIGNAL ACCEPT-CONTEXT POOL &KEY TOOL-SET MAX-PARALLEL REGISTRY AGENTS) | Schedule one assistant step's tool calls by their live concurrency mode. |
| class | `execution` |  | One tool execution's facts, as the scheduler and the pipeline carry them. |
| function | `execution-agent` | (EXECUTION) |  |
| function | `execution-arguments` | (EXECUTION) |  |
| condition | `execution-arguments-not-lossless-error` |  | An execution's arguments are not losslessly JSON-serializable. |
| function | `execution-call-id` | (EXECUTION) |  |
| function | `execution-conclude-turn` | (EXECUTION) |  |
| function | `execution-defer-context` | (EXECUTION) |  |
| function | `execution-from-plist` | (VALUE) | Read VALUE (an EXECUTION or a wire plist) into an EXECUTION. |
| function | `execution-name` | (EXECUTION) |  |
| function | `execution-p` | (OBJECT) |  |
| function | `execution-parent` | (EXECUTION) |  |
| function | `execution-retryable` | (EXECUTION) |  |
| function | `execution-root-call-id` | (EXECUTION) |  |
| function | `execution-safety` | (EXECUTION) |  |
| function | `execution-schema` | (EXECUTION) |  |
| function | `execution-signal` | (EXECUTION) |  |
| function | `execution-to-plist` | (EXECUTION) | Answer EXECUTION as the wire plist the observer waterfalls receive. |
| function | `execution-token` | (EXECUTION) |  |
| function | `execution-tool-set` | (EXECUTION) |  |
| class | `fail-fast-policy` |  | Decline every signal: the pre-policy behaviour, bit for bit. |
| class | `interactive-policy` |  | Call INVOKE-DEBUGGER with the condition so a developer can pick a restart. |
| function | `is-json-schema-record` | (VALUE) | Whether VALUE is a raw schema object here: a plist keyed by strings, or `{}'. |
| function | `is-plain-json-array` | (VALUE) | Whether VALUE is a JSON array here: a general vector. |
| condition | `json-schema-error` |  | A raw schema outside the enforced subset, or an author-schema violation. |
| generic | `json-schema-error-violations` | (CONDITION) |  |
| function | `json-schema-to-py` | (SCHEMA) | Map one JSON-Schema node to a context-free Python type expression. |
| function | `json-schema-to-ts` | (SCHEMA &OPTIONAL (INDENT 0)) | Map one JSON-Schema node to a TypeScript type literal. |
| function | `make-code-run-failed-error` | (MESSAGE) | Build one CODE-RUN-FAILED-ERROR carrying MESSAGE. |
| function | `make-dispatch-pool` | (&KEY LIMIT TIMEOUT (CARRIERS +DISPATCH-CARRIERS+)) | A worker pool whose concurrency cap and dispatch timeout are thunks. |
| function | `make-json-schema-error` | (VIOLATIONS) | Build one JSON-SCHEMA-ERROR from VIOLATIONS, one description per offending path. |
| function | `make-native-tool-executor` | (&KEY MAX-PARALLEL) | A native executor whose group cap is MAX-PARALLEL, a thunk or NIL for the default. |
| function | `make-tool-args-error` | (VIOLATIONS) | Build one TOOL-ARGS-ERROR from VIOLATIONS, one diagnostic per offending path. |
| function | `make-tool-not-found-error` | (TOOL-NAME &OPTIONAL REACHABLE-FROM) | Build one TOOL-NOT-FOUND-ERROR for TOOL-NAME. |
| function | `make-tool-output-error` | (TOOL-NAME VIOLATIONS) | Build one TOOL-OUTPUT-ERROR for TOOL-NAME from VIOLATIONS. |
| function | `make-tool-result` | (&KEY (CONTENT #()) IS-ERROR VALUE VALUE-PRESENT-P ERROR ERROR-PRESENT-P META META-PRESENT-P ADDITIONAL-CONTEXTS ADDITIONAL-CONTEXTS-PRESENT-P CONCLUDES-TURN SOURCE) |  |
| function | `make-tool-runtime-config` | (CONFIG) | Construct TOOLS-CONFIG from row CONFIG, refusing the removed fields. |
| function | `make-tool-runtime-service` | (&REST INITARGS) | Construct a TOOL-RUNTIME-SERVICE from INITARGS. |
| function | `make-tool-stage` | (KIND &KEY EXEC RESULT) |  |
| function | `make-tools-config` | (PLIST) | Construct a TOOLS-CONFIG from PLIST, validated by its schema. |
| condition | `max-parallel-sub-calls-error` |  | The overlap cap is not a positive integer. |
| condition | `missing-cancellation-state-error` |  | A pipeline phase read an execution the registry never prepared. |
| class | `native-tool-executor` |  | Native function calling: every visible capability is declared as itself. |
| condition | `not-lossless-before-projection-error` |  | A tool member a projection has to read is not losslessly JSON. |
| generic | `not-lossless-before-projection-error-name` | (CONDITION) |  |
| generic | `not-lossless-before-projection-error-projection` | (CONDITION) |  |
| generic | `not-lossless-before-projection-error-subject` | (CONDITION) |  |
| function | `parameter-schema-spec-to-json-schema` | (SPEC) | Compile an implicit parameter object into raw JSON Schema. |
| condition | `post-execute-replaces-both-error` |  | An accept decision replaces both the value and the content of a result. |
| condition | `post-execute-replaces-failed-value-error` |  | An accept decision replaces the value of a result that already failed. |
| condition | `present-as-conflict-error` |  | A scope already declares a presentation and is asked to declare another. |
| generic | `present-as-conflict-error-existing` | (CONDITION) |  |
| generic | `present-as-conflict-error-mode` | (CONDITION) |  |
| condition | `present-as-unscoped-error` |  | A presentation was declared on a context-global layer. |
| condition | `ptc-runtime-missing-error` |  | A PTC presentation mode was selected and no PTC runtime is mounted. |
| generic | `ptc-runtime-missing-error-mode` | (CONDITION) |  |
| class | `recovery-policy` |  | Base class: DECIDE-TOOL-RECOVERY / DECIDE-APPROVAL-RECOVERY answer what to do. |
| condition | `removed-tool-config-error` |  | A tools-row field a later release removed is still stated. |
| generic | `removed-tool-config-error-field` | (CONDITION) |  |
| function | `render-tools-sdk` | (SCHEMAS &KEY (PROGRAM-FORMAT FUNCTION-BODY)) | Render the full `tools:sdk' prompt section for the given tool SCHEMAS. |
| function | `render-tools-sdk-py` | (SCHEMAS &KEY (PROGRAM-FORMAT FUNCTION-BODY)) | Render the full `tools:sdk' section under a Python PTC runtime. |
| function | `render-value` | (VALUE) | Render one present program completion VALUE for the model-facing result text. |
| function | `request-approval` | (&OPTIONAL (DECISION ALLOWED-ONCE)) | Answer the refused call with DECISION without asking the channel again. |
| condition | `reserved-tool-name-error` |  | A plugin names a tool the reserved PTC transport already owns. |
| generic | `reserved-tool-name-error-name` | (CONDITION) |  |
| class | `resolved-tool-set` |  | One step's admitted registrations, shared by declarations and dispatch. |
| function | `resolved-tool-set-dispose` | (SET) | Close SET after its step's batch settles; later VIEW answers nothing. |
| function | `resolved-tool-set-p` | (OBJECT) |  |
| function | `resolved-tool-set-view` | (SET SCOPE) | The registrations SET admits for SCOPE, after re-checking they still exist. |
| condition | `restrict-empty-filter-error` |  | A restriction states neither an allow list nor a deny list. |
| condition | `restrict-reserved-name-error` |  | A restriction names the reserved PTC transport. |
| generic | `restrict-reserved-name-error-name` | (CONDITION) |  |
| condition | `restrict-unknown-global-tools-error` |  | A restriction names a tool that is not a global registration. |
| generic | `restrict-unknown-global-tools-error-known` | (CONDITION) |  |
| generic | `restrict-unknown-global-tools-error-unknown` | (CONDITION) |  |
| condition | `restrict-unscoped-error` |  | A restriction was declared on a context-global layer. |
| function | `retry-approval` |  | Ask the approval channel again, at most *MAX-APPROVAL-RETRIES* times. |
| function | `retry-tool-call` | (&OPTIONAL REASON) | Re-run the failed tool body, at most *MAX-TOOL-RETRY-ATTEMPTS* times. |
| class | `retry-transient-policy` |  | Retry failures whose cause is a transient transport/timeout condition. |
| condition | `run-over-not-dispatched-error` |  | A program called a binding after its run ended. |
| generic | `run-over-not-dispatched-error-name` | (CONDITION) |  |
| generic | `run-over-not-dispatched-error-reason` | (CONDITION) |  |
| condition | `run-over-result-discarded-error` |  | A program's binding settled after its run ended. |
| generic | `run-over-result-discarded-error-name` | (CONDITION) |  |
| generic | `run-over-result-discarded-error-reason` | (CONDITION) |  |
| condition | `sandbox-permissions-unsupported-error` |  | A `run_code' call asks to escalate against a runtime that confines nothing. |
| condition | `sandbox-policy-missing-error` |  | A confined PTC runtime is mounted and no sandbox policy service is. |
| condition | `sdk-renderer-missing-error` |  | The loaded runtime's language has no SDK renderer, at the one site that |
| generic | `sdk-renderer-missing-error-language` | (CONDITION) |  |
| condition | `timeout-invalid-error` |  | A `run_code' call states a budget that is not a positive finite number. |
| condition | `timeout-unsupported-error` |  | A `run_code' call states a budget the mounted runtime does not support. |
| class | `tool` |  | One live tool: the static contract plus the context a subclass adds. |
| function | `tool-aborted-before-dispatch-result` | (&OPTIONAL PRIOR) | Canonical result when cancellation prevents tool body invocation. |
| function | `tool-aborted-result` | (&OPTIONAL PRIOR) | Canonical result when cancellation supersedes success after body invocation. |
| condition | `tool-activation-error` |  | A tool's step-time availability condition failed. |
| generic | `tool-activation-error-name` | (CONDITION) |  |
| condition | `tool-approval-refused` |  | The approval channel declined to grant a call; its restarts are now available. |
| generic | `tool-approval-refused-attempt` | (CONDITION) |  |
| generic | `tool-approval-refused-call-id` | (CONDITION) |  |
| generic | `tool-approval-refused-outcome` | (CONDITION) |  |
| generic | `tool-approval-refused-tool-name` | (CONDITION) |  |
| condition | `tool-args-error` |  | Invalid model-generated arguments for a typed tool. |
| generic | `tool-args-error-violations` | (CONDITION) |  |
| class | `tool-argument` |  | Base class of one tool's decoded arguments. |
| generic | `tool-argument-raw` | (OBJECT) |  |
| condition | `tool-arguments-not-detachable-error` |  | A binding call's argument cannot be detached a second time for the log. |
| condition | `tool-batch-execution-error` |  | A batch failed internally after draining the calls it started. |
| generic | `tool-batch-execution-error-cause` | (CONDITION) |  |
| generic | `tool-batch-execution-error-partial` | (CONDITION) |  |
| condition | `tool-call-failed` |  | A tool body signalled an error; the recovery restarts are now available. |
| generic | `tool-call-failed-attempt` | (CONDITION) |  |
| generic | `tool-call-failed-cause` | (CONDITION) |  |
| generic | `tool-call-failed-exec` | (CONDITION) |  |
| class | `tool-decision` |  | One `tools/pre-execute' decision. |
| function | `tool-decision-ask` | (INSTANCE) |  |
| function | `tool-decision-from-plist` | (VALUE) | Read VALUE (a TOOL-DECISION or the listener's plist) into a TOOL-DECISION. |
| function | `tool-decision-info` | (INSTANCE) |  |
| function | `tool-decision-kind` | (INSTANCE) |  |
| function | `tool-decision-p` | (OBJECT) |  |
| function | `tool-decision-reason` | (INSTANCE) |  |
| function | `tool-decision-source` | (INSTANCE) |  |
| function | `tool-decision-to-plist` | (DECISION) | Answer DECISION as the plist the policy waterfall originally spoke. |
| function | `tool-definition-plist` | (DEFINITION) | Answer DEFINITION as the registry-ready wire plist. |
| class | `tool-executor` |  | One deployment's tool execution. |
| condition | `tool-executor-conflict-error` |  | A composition stated a second executor for the same deployment. |
| generic | `tool-executor-conflict-error-existing` | (CONDITION) |  |
| generic | `tool-executor-describe` | (EXECUTOR DEFINITIONS) | EXECUTOR's model-facing description of DEFINITIONS. |
| generic | `tool-executor-execute` | (EXECUTOR INPUT) | Run one assistant step's calls under EXECUTOR. |
| generic | `tool-executor-mode` | (EXECUTOR) | Which presentation EXECUTOR asks the registry for: `:NATIVE' or `:PTC'. |
| condition | `tool-executor-unavailable-error` |  | The composition selected no tool executor. |
| generic | `tool-name` | (OBJECT) |  |
| condition | `tool-not-found-error` |  | A call naming a tool the caller cannot reach. |
| function | `tool-outcome` | (RESULT &KEY CANCELLED (RECOVERIES NIL) (UNDO-GROUP NIL)) | Project RESULT into the outcome shape of docs/condition-outcome.md §6. |
| condition | `tool-output-declaration-error` |  | A registered definition declares no usable output contract. |
| generic | `tool-output-declaration-error-name` | (CONDITION) |  |
| condition | `tool-output-error` |  | A tool body or post-policy value that violates the tool's declared output. |
| generic | `tool-output-error-violations` | (CONDITION) |  |
| function | `tool-p` | (VALUE) | Whether VALUE is a TOOL. |
| condition | `tool-recovery-aborted-error` |  | A recovery handler ended a failed tool call with ABORT-TOOL-CALL. |
| condition | `tool-recovery-unavailable-error` |  | One of the recovery functions was called outside its restart's extent. |
| generic | `tool-recovery-unavailable-error-restart` | (CONDITION) |  |
| class | `tool-result` |  | One tool call's outcome. |
| function | `tool-result-additional-contexts` | (INSTANCE) |  |
| function | `tool-result-additional-contexts-present-p` | (INSTANCE) |  |
| function | `tool-result-concludes-turn-p` | (RESULT) | Whether RESULT asked the agent loop to conclude the turn. |
| function | `tool-result-content` | (INSTANCE) |  |
| function | `tool-result-error` | (INSTANCE) |  |
| function | `tool-result-error-info` | (RESULT) | RESULT's structured `(:NAME ... :CODE ...)' identity, or NIL. |
| function | `tool-result-from-plist` | (RESULT) | Read wire RESULT into a TOOL-RESULT, answering RESULT unchanged when typed. |
| function | `tool-result-is-error-p` | (RESULT) | Whether RESULT failed, as a truth value rather than the wire's T/NIL. |
| function | `tool-result-meta` | (INSTANCE) |  |
| function | `tool-result-meta-present-p` | (INSTANCE) |  |
| condition | `tool-result-not-lossless-error` |  | A durable tool result is not losslessly JSON-serializable. |
| function | `tool-result-p` | (OBJECT) |  |
| function | `tool-result-to-plist` | (RESULT) | Answer RESULT as the wire plist, or RESULT unchanged when already a plist. |
| function | `tool-result-value` | (INSTANCE) |  |
| condition | `tool-retry-exhausted-error` |  | RETRY-TOOL-CALL was invoked after the retry budget was already spent. |
| generic | `tool-retry-exhausted-error-attempts` | (CONDITION) |  |
| generic | `tool-retry-exhausted-error-tool-name` | (CONDITION) |  |
| function | `tool-runtime-all-definitions` | (REGISTRY) | Every tool definition registered anywhere in REGISTRY, deduplicated by name. |
| function | `tool-runtime-all-schemas` | (REGISTRY) | One model-facing schema per tool registered anywhere in REGISTRY. |
| function | `tool-runtime-clear-executor` | (REGISTRY) | Leave REGISTRY with no executor, so every tool batch fails until one is selected. |
| function | `tool-runtime-executable` | (REGISTRY NAME &OPTIONAL SCOPE TOOL-SET) | The definition a call may execute, or NIL when it must fail as an unknown tool. |
| function | `tool-runtime-execute` | (REGISTRY INPUT &KEY (RESULT-FORM PLIST)) | Execute one same-process call through every pipeline stage. |
| function | `tool-runtime-execution-mode` | (REGISTRY INPUT) | Classify a pending call through the caller's visible tool definition. |
| function | `tool-runtime-executor` | (REGISTRY) | The executor REGISTRY dispatches through, or NIL when none is selected. |
| function | `tool-runtime-get` | (REGISTRY NAME &OPTIONAL SCOPE) | The definition NAME resolves to for SCOPE, or NIL when none is visible. |
| function | `tool-runtime-guard` | (REGISTRY CTX GUARD) | Register a monotonic guard after the extensible `tools/pre-execute' waterfall. |
| function | `tool-runtime-max-parallel-sub-calls` | (REGISTRY) | REGISTRY's overlap cap for one program's sub-dispatch calls. |
| function | `tool-runtime-max-retry-attempts` | (REGISTRY) | REGISTRY's retry budget: how many times RETRY-TOOL-CALL may rerun a body. |
| function | `tool-runtime-present-as` | (REGISTRY CTX MODE) | Present CTX's scope tools in MODE instead of the deployment default. |
| function | `tool-runtime-recovery-policy` | (REGISTRY) | REGISTRY's automatic recovery policy, or NIL when it has none. |
| function | `tool-runtime-register` | (REGISTRY CTX DEFINITION &OPTIONAL OPTIONS) | Register DEFINITION through CTX, answering the exact disposer that removes it. |
| function | `tool-runtime-resolve` | (REGISTRY CONTEXT) | Resolve every conditional registration once for the step described by CONTEXT. |
| function | `tool-runtime-restrict` | (REGISTRY CTX FILTER) | Restrict global tools for CTX's scope, answering the exact lifting disposer. |
| function | `tool-runtime-scheduler` | (REGISTRY) | The staged scheduler view of REGISTRY, as a plist of four stages. |
| function | `tool-runtime-schemas` | (REGISTRY &OPTIONAL SCOPE TOOL-SET) | One deep-cloned model-facing schema per visible tool, in view order. |
| class | `tool-runtime-service` |  | Tool registry and execution pipeline, provided as the `tools' service. |
| generic | `tool-runtime-service-approval` | (OBJECT) |  |
| generic | `tool-runtime-service-configuration` | (OBJECT) |  |
| generic | `tool-runtime-service-context` | (OBJECT) |  |
| generic | `tool-runtime-service-ptc-runtime` | (OBJECT) |  |
| generic | `tool-runtime-service-sandbox-policy` | (OBJECT) |  |
| generic | `tool-runtime-service-system-prompt` | (OBJECT) |  |
| generic | `tool-runtime-service-warn` | (OBJECT) |  |
| generic | `tool-runtime-service-working-directory` | (OBJECT) |  |
| function | `tool-runtime-set-executor` | (REGISTRY EXECUTOR) | Select EXECUTOR for REGISTRY, answering the disposer that restores native. |
| function | `tool-runtime-set-max-parallel-sub-calls` | (REGISTRY VALUE) | Set REGISTRY's overlap cap to VALUE, refusing a non-positive integer. |
| function | `tool-runtime-transport-schema` | (REGISTRY) | The `run_code' transport's model-facing schema, built on first need. |
| generic | `tool-safety` | (OBJECT) |  |
| class | `tool-scheduler` |  | The staged tool scheduler's four stages, as objects rather than a plist. |
| function | `tool-scheduler-dispatch` | (INSTANCE) |  |
| function | `tool-scheduler-finalize` | (INSTANCE) |  |
| function | `tool-scheduler-finish` | (INSTANCE) |  |
| function | `tool-scheduler-prepare` | (INSTANCE) |  |
| class | `tool-stage` |  | One scheduler step: its KIND, the execution it concerns, and any result. |
| function | `tool-stage-exec` | (INSTANCE) |  |
| function | `tool-stage-kind` | (INSTANCE) |  |
| function | `tool-stage-result` | (INSTANCE) |  |
| condition | `tool-timeout-not-finite-error` |  | A registered definition's timeout is stated and is not a positive number. |
| generic | `tool-timeout-not-finite-error-name` | (CONDITION) |  |
| generic | `tool-value->json` | (VALUE) | Convert a tool body's VALUE to the lossless JSON value the registry stores. |
| condition | `tool-when-not-callable-error` |  | A registration's `when' option is not a function. |
| generic | `tool-when-not-callable-error-name` | (CONDITION) |  |
| class | `tools-config` |  |  |
| generic | `tools-config-max-tool-retry-attempts` | (OBJECT) |  |
| condition | `tools-error` |  | Base for every refusal this module authors itself, other than the five |
| generic | `tools-error-code` | (CONDITION) |  |
| function | `transient-provider-failure-p` | (CONDITION) | True when the PROVIDER-REQUEST-FAILED's failure snapshot is transient. |
| function | `transient-tool-failure-p` | (CAUSE) | True when CAUSE looks like a transport/timeout failure rather than a bug. |
| condition | `uncommitted-tool-calls-error` |  | The scheduler settled fewer calls than it started, with nothing left in |
| condition | `unprepared-execution-error` |  | A pipeline phase read the deferred contexts of an execution that has none. |
| condition | `unsupported-runtime-language-error` |  | A mounted PTC runtime's language has no entry in a per-language table. |
| generic | `unsupported-runtime-language-error-known` | (CONDITION) |  |
| generic | `unsupported-runtime-language-error-language` | (CONDITION) |  |
| generic | `unsupported-runtime-language-error-table` | (CONDITION) |  |
| function | `validate-args` | (SPEC ARGS) | Return the violations of ARGS against the parameter schema SPEC, or NIL. |
| function | `validate-json-schema-value` | (SCHEMA VALUE &OPTIONAL (PATH value)) | Return the violations of VALUE against SCHEMA, or NIL when VALUE conforms. |
| function | `value-schema-spec-to-json-schema` | (SPEC) | Compile one author-facing value schema to the enforced raw JSON Schema subset. |
| macro | `with-tool-recovery` | ((POLICY) &BODY BODY) | Evaluate BODY with POLICY deciding failed tool calls and refused approvals. |
| macro | `with-turn-recovery` | ((POLICY) &BODY BODY) | RUN-TURN's wrapper name: same as WITH-TOOL-RECOVERY, kept for the turn API. |

