(defsystem "eikonal.harness.core.tools"
  :description "Common Lisp port of the harness tool schema layer and registry"
  :long-description
  "Port of @deepseek-ai/dsh-tools from TypeScript to Common Lisp.

The schema layer — the enforced JSON Schema subset (`json-schema.ts`), the
author-facing schema DSL and its definition builder (`schema.ts`), and the two SDK
projections (`ts-types.ts`, `py-types.ts`) — landed first; the runtime (`index.ts`),
the PTC bridge (`ptc.ts`), and the fixture factory (`testing.ts`) followed into the
same system.  `presentation.ts` and `types.ts` carry types alone and are recorded
as not ported.

The runtime layer turns the layer count from two dependencies into a dozen, and
each one is a seam this registry sits ON rather than merely mentions: `cordis' and
`schemastery' are the framework, `dsh-core-scope' is the layer store a per-agent
view is derived from, `dsh-core-system-prompt' receives the wire providers and the
two collapsed-mode sections, `dsh-core-session' and `dsh-core-agent' are the durable
log a `run_code' sub-dispatch is written to, and the four capability seams —
`sandbox', `sandbox-policy', `ptc-runtime', and `user-approval' — are what the
transport reads at use time.  `dsh-llm' is a dependency for the harness error base,
the content-block model, and the user message a deferred image context is built
from; `dsh-util-values' supplies the lossless-JSON judgements and the snapshots the
pipeline's materialization boundary makes, and `dsh-util-json' the wire-object
reader the schema model and the tool-definition model are both spelled with;
`dsh-util-timeout' supplies the abort signal and its listener, which is what
cancellation is expressed on here.  `dsh-brand' and `dsh-invariants' are recorded
as not ported, so neither is a dependency; the two `invariant.ts' companions go
with the invariants service."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "lparallel"
               "eikonal.harness.util.threads"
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
  :in-order-to ((test-op (test-op "eikonal.harness.core.tools/tests"))))

(defsystem "eikonal.harness.core.tools/tests"
  :description "FiveAM test suite for the tool schema layer and the tool registry"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.core.tools"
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
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.ptc-runtime"
               "eikonal.harness.test-support.ptc-runtime-testkit"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tool-executor-ptc"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.test-support.fs-testkit"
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
                             (:file "ptc")
                             (:file "properties"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.core.tools/tests '#:run-tests)))
