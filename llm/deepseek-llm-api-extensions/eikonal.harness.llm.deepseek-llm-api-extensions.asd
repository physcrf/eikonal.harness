(defsystem "eikonal.harness.llm.deepseek-llm-api-extensions"
  :description "Common Lisp port of the DeepSeek LLM API extension registry"
  :long-description
  "Port of @deepseek-ai/dsh-deepseek-llm-api-extensions from TypeScript to
Common Lisp.

Plugins own independent top-level request fields while the official adapter
performs one preparation and acceptance transaction.  A provider registered for
one field answers a prepared value and, optionally, a commit that runs only after
the provider confirmed acceptance; every registered provider's commit settles
together, and repeated calls join the same settlement.

The original's provider is an object with one `prepare` method, its service is
registered under a camelCase name, and its provider table is a JavaScript Map
whose order the answers come back in.  A provider is a function here, the service
name is the hyphenated class name, a list of field names keeps the order, and
every entry point takes the reading context first, which is what the original's
traceable proxy supplies.  See the source file header for each deliberate
difference."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis" "eikonal.harness.util.timeout" "eikonal.harness.util.values")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "api-extensions"))))
  :in-order-to ((test-op (test-op "eikonal.harness.llm.deepseek-llm-api-extensions/tests"))))

(defsystem "eikonal.harness.llm.deepseek-llm-api-extensions/tests"
  :description "FiveAM test suite for the DeepSeek LLM API extension registry port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.llm.deepseek-llm-api-extensions" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.llm.deepseek-llm-api-extensions/tests '#:run-tests)))
