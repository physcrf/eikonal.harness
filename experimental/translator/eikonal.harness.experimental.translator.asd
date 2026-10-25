(defsystem "eikonal.harness.experimental.translator"
  :description "Common Lisp port of the translator's anonymous provider protocols"
  :long-description
  "Port of @deepseek-ai/dsh-translator from TypeScript to Common Lisp.

PROVIDER.LISP is ported: the safe translation diagnostics, the endpoint fingerprint
that identifies anonymous request semantics, the Chinese-tag normalization each
provider spells its own way, the two request shapes, the two response parsers, and
the durable record validation and identity key.

Not ported yet: the network call with its deadline and byte ceiling, the storage
writer, and the plugin service.  See log.md.

Components load in the order PACKAGE, PROVIDER."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json" "eikonal.harness.util.crypto")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "provider"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.translator/tests"))))

(defsystem "eikonal.harness.experimental.translator/tests"
  :description "FiveAM test suite for the translator protocols"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.translator" "eikonal.harness.util.json" "eikonal.harness.util.crypto" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.translator/tests '#:run-tests)))
