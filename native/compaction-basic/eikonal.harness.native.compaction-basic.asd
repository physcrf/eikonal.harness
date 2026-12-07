(defsystem "eikonal.harness.native.compaction-basic"
  :description "The replay-aware basic compaction backend as a native service"
  :long-description
  "Port of compaction/compaction-basic.  The replay-aware selection, the
default one-shot summarizer and its checkpoint framing, the log-recorded
transaction, and the routed-model policy are unchanged; the plugin tail becomes a
plain native service whose dependencies arrive as constructor arguments, whose
activate keeps every listener disposer, and whose deactivate runs them in reverse.

The native class deliberately does not subclass the seam's `compaction-engine':
that class is a plain native service, and the backend owns its own state.  Instead
its methods specialize the native seam's three generic functions --
compaction-engine-compact-if-needed, -compact-now, and -compact-region -- so a
consumer that imports them from EIKONAL.HARNESS.NATIVE.COMPACTION keeps working
with the object the composition provides under the shared `compaction' name.

The conversation-meter seam is owned by this system: `@deepseek-ai/dsh-token-meter'
is not ported, the substitute seam lives in METER.LISP, and the real provider
(EIKONAL.HARNESS.NATIVE.TOKEN-METER) specializes that class and implements its two
generic functions.  The package exports those symbols, so a deployment meter
dispatches unchanged; the meter itself is a constructor argument.

The components load in the order PACKAGE, ERRORS, TYPES, CONFIG, METER, SUMMARIZER,
REGION, INDEX.  ERRORS is every refusal the package authors itself; CONFIG owns
validation and policy resolution; SUMMARIZER is the default LLM call and framing;
REGION prices and commits a span; INDEX is the service last and specializes the
seam's generics."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               "alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.native.config"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "core-package")
                             (:file "core-errors")
                             (:file "core-brand")
                             (:file "core-checkpoint")
                             (:file "core-vocabulary")
                             (:file "core-tool-pairing")
                             (:file "core-index")
                             (:file "offload-package")
                             (:file "offload-errors")
                             (:file "offload-project-message")
                             (:file "offload-projection")
                             (:file "offload-image-offload")
                             (:file "offload-index")
                             (:file "pruner-package")
                             (:file "pruner-errors")
                             (:file "pruner-config")
                             (:file "pruner-index")
                             (:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "config")
                             (:file "meter")
                             (:file "summarizer")
                             (:file "region")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.compaction-basic/tests"))))

(defsystem "eikonal.harness.native.compaction-basic/tests"
  :description "FiveAM suite for the native basic compaction backend"
  :depends-on (
               "eikonal.harness.test-support.llm-testkit"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.compaction-testkit" "eikonal.harness.native.compaction-basic"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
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
                             (:file "engine")
                             (:file "pruner-test-package")
                             (:file "pruner-test-suite")
                             (:file "pruner-test-cases")
                             (:file "offload-test-package")
                             (:file "offload-test-suite")
                             (:file "offload-test-projection")
                             (:file "offload-test-plugin")
                             (:file "offload-test-image-offload")
                             (:file "core-test-package")
                             (:file "core-test-suite")
                             (:file "core-test-service")
                             (:file "core-test-tool-pairing"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.compaction-basic/tests '#:run-tests)))
