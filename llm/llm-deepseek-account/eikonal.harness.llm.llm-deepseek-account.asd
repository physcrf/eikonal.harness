(defsystem "eikonal.harness.llm.llm-deepseek-account"
  :description "Common Lisp port of the DeepSeek account route's configuration"
  :long-description
  "Port of @deepseek-ai/dsh-llm-deepseek-account's configuration half.

INDEX.LISP resolves one account configuration generation: the Messages settings, the
`/models' listing endpoint and its timing, and the validated per-model overrides.

CATALOG.LISP resolves the account catalog: version gating, this build's knowledge, and
deployment overrides layered over a listing.
LISTING.LISP decodes the `/models' body into catalog entries.
Not ported: the account service itself (token exchange and the listing request), and the
runtime that caches the listing; those are compositions over these facts.

Components load in the order PACKAGE, INDEX, CATALOG, LISTING, ADMIT, CACHE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.llm.llm" "eikonal.harness.llm.llm-deepseek" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")
                             (:file "catalog")
                             (:file "listing")
                             (:file "admit")
                             (:file "cache"))))
  :in-order-to ((test-op (test-op "eikonal.harness.llm.llm-deepseek-account/tests"))))

(defsystem "eikonal.harness.llm.llm-deepseek-account/tests"
  :description "FiveAM test suite for the DeepSeek account route port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.llm.llm-deepseek-account" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.llm.llm-deepseek-account/tests '#:run-tests)))
