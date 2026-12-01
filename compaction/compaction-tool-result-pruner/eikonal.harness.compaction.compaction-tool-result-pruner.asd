(defsystem "eikonal.harness.compaction.compaction-tool-result-pruner"
  :description "Common Lisp port of the harness tool-result pruning service"
  :long-description
  "Port of @deepseek-ai/dsh-compaction-tool-result-pruner from TypeScript to
Common Lisp.

A replay-safe, model-free pruning service: it replaces the over-budget middle of
one `tool/result' surface node's text with a fixed marker, preserving rich-block
order and every other member of the event, and records the replacement through the
`compaction/prune' shadow-price event so a pure consumer can subtract the shadowed
node's price.

The components load in the order PACKAGE, ERRORS, CONFIG, INDEX.  CONFIG owns the
budgets, the marker, the code-point measure, and the resolution; INDEX is the
service and its plugin.

`@deepseek-ai/dsh-token-meter' is recorded as not ported throughout this
repository (`llm/token-meter' is one of the packages log.md's §4.6 lists as not
ported), and this service genuinely requires its pricing: every replacement's
logged `compaction/prune' carries the shadowed node's estimated token count.
Rather than invent an estimator, the service takes one as an explicit construction
argument — TOOL-RESULT-PRUNER-ESTIMATE-MESSAGE, a function of one message — and
refuses at the pricing site when none was given.  See the index header.

`@deepseek-ai/dsh-invariants' is likewise not ported, so the original's
`runs under real invariants between closed steps but not outside a turn' case has
no counterpart."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.native.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.compaction.compaction-tool-result-pruner/tests"))))

(defsystem "eikonal.harness.compaction.compaction-tool-result-pruner/tests"
  :description "FiveAM test suite for the tool-result pruner port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.compaction.compaction-tool-result-pruner"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.compaction-image-offload"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "pruner"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.compaction.compaction-tool-result-pruner/tests
                          '#:run-tests)))
