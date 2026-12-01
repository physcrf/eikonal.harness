(defsystem "eikonal.harness.native.compaction-tool-result-pruner"
  :description "The model-free tool-result pruner as a native service"
  :long-description
  "P3 migration of compaction/compaction-tool-result-pruner.  The fixed marker, the
low-friction budgets, the code-point measure, the content transform, the stable
snapshot pass, the shadow-price event, and the replay contract are unchanged; the
plugin tail becomes a plain native service whose budget and estimator arrive as
constructor arguments, whose activate resolves the budgets and keeps every
disposer, and whose deactivate runs them in reverse.

The native class deliberately does not subclass `cordis:service'.  Instead the
compatibility methods at the end of INDEX.LISP specialize the legacy package's two
generic accessors -- `%config' and TOOL-RESULT-PRUNER-ESTIMATE-MESSAGE -- on this
class, so a consumer that still imports the legacy
TOOL-RESULT-PRUNER-PRUNE-SESSION keeps working with the object the composition
provides under the shared `tool-result-pruner' name.  Native consumers call the
same function names from this package.

The estimator remains an explicit constructor argument, as it was in the legacy
port: `@deepseek-ai/dsh-token-meter' is recorded as not ported in this repository,
and the service genuinely requires its pricing.  The row's `:inject' list still
names the meter provider, and the hosted rule supplies the estimator function.

The components load in the order PACKAGE, ERRORS, CONFIG, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.core.session"
               "eikonal.harness.native.llm"
               "eikonal.harness.compaction.compaction-tool-result-pruner"
               "eikonal.harness.compaction.compaction-basic")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.compaction-tool-result-pruner/tests"))))

(defsystem "eikonal.harness.native.compaction-tool-result-pruner/tests"
  :description "FiveAM test suite for the native tool-result pruner"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.compaction-tool-result-pruner"
               "eikonal.harness.native.compat"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.native.llm"
               "eikonal.harness.compaction.compaction-tool-result-pruner"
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
             (symbol-call '#:eikonal.harness.native.compaction-tool-result-pruner/tests
                          '#:run-tests)))
