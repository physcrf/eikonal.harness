(defsystem "dsh.core.tools"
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
  :depends-on ("cordis"
               "schemastery"
               "dsh.util.values"
               "dsh.util.json"
               "dsh.util.timeout"
               "dsh.llm.llm"
               "dsh.core.scope"
               "dsh.core.system-prompt"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.fs.fs-local"
               "dsh.session.working-directory"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.ptc-runtime.ptc-runtime"
               "dsh.interaction.user-approval")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "json-schema")
                             (:file "schema")
                             (:file "ts-types")
                             (:file "py-types")
                             (:file "index")
                             (:file "testing"))))
  :in-order-to ((test-op (test-op "dsh.core.tools/tests"))))

(defsystem "dsh.core.tools/tests"
  :description "FiveAM test suite for the tool schema layer and the tool registry"
  :depends-on ("dsh.core.tools"
               "dsh.util.values"
               "dsh.util.json"
               "dsh.util.timeout"
               "dsh.llm.llm"
               "dsh.core.scope"
               "dsh.core.system-prompt"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.interaction.user-approval"
               "dsh.ptc-runtime.ptc-runtime"
               "dsh.session.session-projection"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "json-schema")
                             (:file "schema")
                             (:file "ts-types")
                             (:file "py-types")
                             (:file "tools")
                             (:file "scoped")
                             (:file "execution-mode")
                             (:file "ptc")
                             (:file "properties"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.core.tools/tests '#:run-tests)))