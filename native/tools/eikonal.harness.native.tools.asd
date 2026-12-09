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
  :depends-on ("alexandria" "eikonal.harness.util.closed-set"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "lparallel"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.service"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.workspace"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.user-approval")
  :serial t
  :components ((:module "src"
                :serial t
                :components (;; merged from native/ptc-runtime (RH3.4): its
                             ;; package must exist before this system's PACKAGE
                             ;; imports from it.
                             (:file "ptc-runtime-package")
                             (:file "ptc-runtime-errors")
                             (:file "ptc-runtime-index")
                             (:file "package")
                             (:file "errors")
                             (:file "execution")
                             (:file "recovery")
                             (:file "recovery-policy")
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
                             (:file "run-code")
                             ;; merged from native/timeout-policy (RH3.4): the
                             ;; tool dispatch timeout policy.
                             (:file "timeout-policy-package")
                             (:file "timeout-policy-index")
                             ;; merged from native/mcp-resources (RH3.4): its
                             ;; provider registers through this runtime.
                             (:file "mcp-resources-package")
                             (:file "mcp-resources-errors")
                             (:file "mcp-resources-render")
                             (:file "mcp-resources-effect")
                             (:file "mcp-resources-tools")
                             (:file "mcp-resources-index")
                             ;; merged from native/user-questions (RH3.4): the
                             ;; human-question seam is consumed by the tools.
                             (:file "user-questions-package")
                             (:file "user-questions-errors")
                             (:file "user-questions-timed")
                             (:file "user-questions-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tools/tests"))))

(defsystem "eikonal.harness.native.tools/tests"
  :description "FiveAM suite for the native tool schema layer, registry, and pipeline"
  :depends-on ("eikonal.harness.test-support"

               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.tools"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.workspace"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.fs"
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
                             (:file "recovery-policy")
                             (:file "scoped")
                             (:file "execution-mode")
                             (:file "activation")
                             (:file "executor")
                             (:file "dispatch-pool")
                             (:file "ptc")
                             (:file "properties"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tools/tests '#:run-tests)))

(defsystem "eikonal.harness.native.tools/timeout-policy.tests"
  :description "FiveAM suite for the tool dispatch timeout policy merged into tools"
  :depends-on ("eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.host"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "timeout-policy-package")
                             (:file "timeout-policy-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.timeout-policy/tests '#:run-tests)))

(defsystem "eikonal.harness.native.tools/mcp-resources.tests"
  :description "FiveAM suite for the MCP resource provider merged into tools"
  :depends-on ("eikonal.harness.native.tools"
               "eikonal.harness.native.host"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "mcp-resources-package")
                             (:file "mcp-resources-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.mcp-resources/tests '#:run-tests)))

(defsystem "eikonal.harness.native.tools/ptc-runtime.tests"
  :description "FiveAM suite for the PTC runtime merged into tools"
  :depends-on ("eikonal.harness.native.tools"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "ptc-runtime-package")
                             (:file "ptc-runtime-suite")
                             (:file "ptc-runtime-reserved")
                             (:file "ptc-runtime-service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.ptc-runtime/tests '#:run-tests)))

(defsystem "eikonal.harness.native.tools/user-questions.tests"
  :description "FiveAM suite for the human-question seam merged into tools"
  :depends-on ("eikonal.harness.native.tools"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "user-questions-package")
                             (:file "user-questions-suite")
                             (:file "user-questions-timed")
                             (:file "user-questions-user-questions"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.user-questions/tests '#:run-tests)))
