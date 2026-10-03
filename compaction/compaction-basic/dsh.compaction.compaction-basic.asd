(defsystem "dsh.compaction.compaction-basic"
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

`@deepseek-ai/dsh-token-meter' and `@deepseek-ai/dsh-compaction-tool-result-pruner'
are not ported in this checkout.  What the backend consumes from them is
substituted by an explicit seam defined in METER.LISP — a measurement plist plus
two generic functions registered under the `token-meter' name, exactly as the
original's `ctx.tokenMeter' is — and by an optional `tool-result-pruner' protocol
resolved through the context.  No projection unit, replay fold, or pruning
algorithm is ported; a composition supplies those.  The original's
`@deepseek-ai/dsh-invariants' companion is likewise not ported, its mechanism
being a diagnostics service this checkout lacks."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.llm.llm"
               "dsh.compaction.compaction"
               "dsh.util.values"
               "dsh.util.timeout"
               "dsh.util.crypto")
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
  :in-order-to ((test-op (test-op "dsh.compaction.compaction-basic/tests"))))

(defsystem "dsh.compaction.compaction-basic/tests"
  :description "FiveAM test suite for the basic compaction backend port"
  :depends-on ("dsh.compaction.compaction-basic"
               "cordis"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.llm.llm"
               "dsh.compaction.compaction"
               "dsh.util.values"
               "dsh.util.timeout"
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
             (symbol-call '#:dsh.compaction.compaction-basic/tests '#:run-tests)))