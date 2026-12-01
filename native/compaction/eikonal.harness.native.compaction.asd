(defsystem "eikonal.harness.native.compaction"
  :description "The compaction capability seam as a native service"
  :long-description
  "P3 migration of compaction/compaction.  The brand, the checkpoint source, the
closed trigger and manual-failure vocabularies, the result readers, and the
tool-pairing balance fold are copied unchanged; the `cordis:defservice' tail
becomes COMPACTION-ENGINE, a plain DEFINE-SERVICE class that is not a
`cordis:service'.  The seam has no service dependency of its own, so the class
keeps only the disposer list its ACTIVATE resets and its DEACTIVATE runs in
reverse.  The native service's own name (its class keyword) is what the adapter's
`:provide' alist maps onto the consumer-visible key.

The system names the legacy package on purpose: it is the bridged anchor for the
transition.  +COMPACTION-SERVICE-NAME+ and the whole refusal family are imported
and re-exported, so the key a consumer resolves and the condition a legacy
provider signals are the same objects under both spellings.  The three protocol
generics are specialized in both directions at the end of INDEX.LISP: a legacy
provider (BASIC-COMPACTION-ENGINE) dispatches a native consumer through the legacy
generic, and a native provider dispatches a legacy consumer through the native
generic.  The bridge goes away with the legacy package.

The components load in the order PACKAGE, ERRORS, BRAND, CHECKPOINT, VOCABULARY,
TOOL-PAIRING, INDEX.  BRAND is `brand.ts', CHECKPOINT is the cordis-free leaf the
client and wire programs can name, and VOCABULARY is `types.ts' — a module of
types upstream, so its closed unions and its result shape live on readers here.
ERRORS authors nothing: the refusal family lives in the legacy package and is
imported so one handler catches both spellings.

`@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
repository, so `invariant.ts' — the durable-goal-stream diagnostic companion —
and its spec have no counterpart.  `@deepseek-ai/dsh-brand' is likewise not
ported: COMPACTION-ID is a plain string."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.compaction.compaction"
               "eikonal.harness.core.session"
               "eikonal.harness.native.llm")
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.compaction/tests"))))

(defsystem "eikonal.harness.native.compaction/tests"
  :description "FiveAM test suite for the native compaction seam"
  :depends-on ("eikonal.harness.native.compaction"
               "eikonal.harness.test-support.compaction-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.compaction.compaction"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.values"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service")
                             (:file "tool-pairing"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.compaction/tests '#:run-tests)))
