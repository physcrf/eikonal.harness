(defsystem "eikonal.harness.llm.llm-deepseek-api-key"
  :description "Common Lisp port of the DeepSeek API-key provider route"
  :long-description
  "Port of @deepseek-ai/dsh-llm-deepseek-api-key from TypeScript to Common Lisp.

INDEX.LISP is the credential decision: the credential reference the configuration
names, the credentials-service-first resolution, the launching-environment fallback,
the MISSING_CREDENTIAL refusal, and the provider descriptor the LLM registry records.

Not ported: mounting the provider (registering the descriptor and the auth/discovery
hooks with a live LLM registry), which is a composition over these functions.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.native.llm" "eikonal.harness.native.llm-deepseek" "eikonal.harness.credentials.credentials")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.llm.llm-deepseek-api-key/tests"))))

(defsystem "eikonal.harness.llm.llm-deepseek-api-key/tests"
  :description "FiveAM test suite for the DeepSeek API-key route port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.llm.llm-deepseek-api-key" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.llm.llm-deepseek-api-key/tests '#:run-tests)))
