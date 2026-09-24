(defsystem "dsh.core.tools"
  :description "Common Lisp port of the harness tool schema layer and registry"
  :long-description
  "Port of @deepseek-ai/dsh-tools from TypeScript to Common Lisp.

This batch lands the schema layer: the enforced JSON Schema subset
(`json-schema.ts`) and the author-facing schema DSL that compiles to it
(`schema.ts`).  The rest of the package — `index.ts`'s tool runtime, `ptc.ts`,
`presentation.ts`, and `testing.ts` — is landed by later batches into this same
system, and `defineTool` comes with `index.ts` because what it returns is that
file's tool definition.

`dsh-llm' is a dependency for the harness error base only.  `dsh-util-values'
supplies the lossless-JSON judgement the raw-schema boundary makes, and
`dsh-util-json' the wire-object reader and the empty-object marker, both of
which the schema model spells the way the rest of this port does.
`dsh-brand' and `dsh-invariants' are recorded as not ported, so neither is a
dependency; the two `invariant.ts' companions go with the invariants service."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.util.values"
               "dsh.util.json"
               "dsh.llm.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "json-schema")
                             (:file "schema")
                             (:file "ts-types")
                             (:file "py-types"))))
  :in-order-to ((test-op (test-op "dsh.core.tools/tests"))))

(defsystem "dsh.core.tools/tests"
  :description "FiveAM test suite for the tool schema layer"
  :depends-on ("dsh.core.tools"
               "dsh.util.values"
               "dsh.util.json"
               "dsh.llm.llm"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "json-schema")
                             (:file "schema")
                             (:file "ts-types")
                             (:file "py-types"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.core.tools/tests '#:run-tests)))