(defsystem "eikonal.harness.native.tools"
  :description "The harness tool schema layer, registry, pipeline, and PTC bridge as native code"
  :long-description
  "Native port of core/tools (the `tools' row): the enforced JSON Schema subset, the
author-facing schema DSL and its two SDK projections, the tool definition reader,
the scoped registry, the execution pipeline, the staged scheduler, the batch
dispatcher, the executor protocol, and the reserved `run_code' transport.

The upstream's `defservice' tail becomes TOOL-RUNTIME-SERVICE, a plain
DEFINE-SERVICE class that is not a framework service.  Its registration context,
the prompt registry, and the four optional capability seams — the PTC runtime,
the approval channel, the sandbox policy, and the working directory — are
constructor arguments, so no body resolves a service through
a context lookup.  ACTIVATE registers the tool-schema provider and keeps its
disposer; DEACTIVATE runs every disposer in reverse.  The `tools/change',
`tools/pre-execute', `tools/execute', `tools/post-execute', `tools/result',
`tools/outcome' and `tools/ptc-dispatch-log' notifications still dispatch through
the host's event bus, because that is where consumers register their
listeners.

The service lookups the old helpers performed are explicit arguments now:
EXECUTE-TOOL-BATCH takes `:REGISTRY' and `:AGENTS', and the native executor
forwards the two from the loop's input plist.

The components load in the order PACKAGE, ERRORS, EXECUTION, RECOVERY, RESULT,
OUTCOME, JSON-SCHEMA, SCHEMA, TOOL, EXECUTOR-PROTOCOL, TS-TYPES, PY-TYPES, INDEX,
RESULT-PLUMBING, REGISTRY, EXECUTION-PIPELINE, SCHEDULER, DISPATCH-POOL, BATCH,
EXECUTOR, TESTING, RUN-CODE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "lparallel"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.service"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.ptc-runtime"
               "eikonal.harness.native.user-approval")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "execution")
                             (:file "recovery")
                             (:file "result")
                             (:file "outcome")
                             (:file "json-schema")
                             (:file "schema")
                             (:file "tool")
                             (:file "executor-protocol")
                             (:file "ts-types")
                             (:file "py-types")
                             (:file "index")
                             (:file "result-plumbing")
                             (:file "registry")
                             (:file "execution-pipeline")
                             (:file "scheduler")
                             (:file "dispatch-pool")
                             (:file "batch")
                             (:file "executor")
                             (:file "testing")
                             (:file "run-code"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tools/tests"))))

(defsystem "eikonal.harness.native.tools/tests"
  :description "FiveAM suite for the native tool schema layer, registry, and pipeline"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"

               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.test-support.ptc-runtime-testkit"
               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.tools"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.ptc-runtime"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.native.fs"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "json-schema")
                             (:file "schema")
                             (:file "outcome")
                             (:file "typed-tool")
                             (:file "ts-types")
                             (:file "py-types")
                             (:file "tools")
                             (:file "scoped")
                             (:file "execution-mode")
                             (:file "activation")
                             (:file "executor")
                             (:file "dispatch-pool")
                             (:file "ptc")
                             (:file "properties"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tools/tests '#:run-tests)))
