(defsystem "eikonal.harness.compaction.compaction-basic"
  :description "Common Lisp port of the harness replay-aware basic compaction backend"
  :long-description
  "Port of @deepseek-ai/dsh-compaction-basic from TypeScript to Common Lisp.

BASIC-COMPACTION-ENGINE is the concrete `compaction' service: it selects a
compactable surface range by replay-aware pressure, summarizes it through the
LLM seam, and replaces the span with one framed checkpoint.  It is the port of
`src/index.ts' (the plugin), `src/config.ts' (hand-written load-time validation
and routed-model policy resolution), `src/region.ts' (surface retention selection
and the shared log-recorded transaction), `src/summarizer.ts' (the default
one-shot summarization call and checkpoint framing), and `src/types.ts' (the
resolved-shape readers).

The components load in the order PACKAGE, ERRORS, TYPES, CONFIG, METER,
SUMMARIZER, REGION, INDEX.  ERRORS is every refusal the package authors itself
and precedes the code that signals them; CONFIG owns validation and policy
resolution and stands before REGION, which prices a range with it; INDEX is the
plugin last and depends on all of them.

`@deepseek-ai/dsh-token-meter' is not ported in this checkout.  What the backend
consumes from it is substituted by an explicit seam defined in METER.LISP — a
measurement plist plus two generic functions registered under the `token-meter'
name, exactly as the original's `ctx.tokenMeter' is.  The optional
`tool-result-pruner' service is resolved through the context under the provider
package's own name, which this system depends on so that the symbol and the
`pruneSession' entry point can be imported.  The original's
`@deepseek-ai/dsh-invariants' companion is likewise not ported, its mechanism
being a diagnostics service this checkout lacks."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               "alexandria" "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.compaction.compaction"
               ;; The optional pruner seam's service name and entry point are
               ;; imported, not spelled locally: a context resolves a name by
               ;; identity, so the engine can only reach that registration through
               ;; the provider's own symbol.  The build edge is what makes the
               ;; import resolvable; the runtime lookup stays optional.
               "eikonal.harness.compaction.compaction-tool-result-pruner"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "config")
                             (:file "meter")
                             (:file "summarizer")
                             (:file "region")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.compaction.compaction-basic/tests"))))

(defsystem "eikonal.harness.compaction.compaction-basic/tests"
  :description "FiveAM test suite for the basic compaction backend port"
  :depends-on (
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.util.test-support"
               "eikonal.harness.compaction.compaction-basic"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.compaction.compaction"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "config")
                             (:file "summarizer")
                             (:file "region")
                             (:file "engine"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.compaction.compaction-basic/tests '#:run-tests)))
