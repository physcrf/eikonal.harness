(defsystem "dsh.compaction.compaction"
  :description "Common Lisp port of the harness compaction capability seam"
  :long-description
  "Port of @deepseek-ai/dsh-compaction from TypeScript to Common Lisp.

COMPACTION-ENGINE is the seam's one abstract service, registered as the
`compaction' service: a backend decides when to compact and replaces a history
range with one summary node.  The seam also owns the checkpoint source the
replacement user message is correlated with (CHECKPOINT.LISP), the tool-pairing
balance the safe cuts are derived from (TOOL-PAIRING.LISP), and the
`compaction/*' session-event vocabulary (VOCABULARY.LISP).

The components load in the order PACKAGE, ERRORS, BRAND, CHECKPOINT, VOCABULARY,
TOOL-PAIRING, INDEX.  BRAND is `brand.ts', CHECKPOINT is the cordis-free leaf the
client and wire programs can name, and VOCABULARY is `types.ts' — a module of
types upstream, so its closed unions and its result shape live on readers here.

`@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
repository, so `invariant.ts' — the durable-goal-stream diagnostic companion —
and its spec have no counterpart.  `@deepseek-ai/dsh-brand' is likewise not
ported: COMPACTIONID is a plain string."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "dsh.core.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "brand")
                             (:file "checkpoint")
                             (:file "vocabulary")
                             (:file "tool-pairing")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.compaction.compaction/tests"))))

(defsystem "dsh.compaction.compaction/tests"
  :description "FiveAM test suite for the compaction seam port"
  :depends-on ("dsh.compaction.compaction"
               "cordis"
               "dsh.core.session"
               "dsh.llm.llm"
               "dsh.util.values"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service")
                             (:file "tool-pairing"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.compaction.compaction/tests '#:run-tests)))