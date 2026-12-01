(defsystem "eikonal.harness.llm.llm"
  :description "Common Lisp port of the harness provider-neutral LLM vocabulary and service"
  :long-description
  "Port of @deepseek-ai/dsh-llm from TypeScript to Common Lisp.

The canonical provider-neutral message and streaming vocabulary the loop, the
session log, and every plugin share, plus the algorithms over it that do not
need a service: the incremental chunk-to-message assembler, the compact
per-attempt stream and its readers, content projection for files and images,
retry-policy resolution, adapter-failure normalization, the harness error base,
call-config identity, API-key judgement, and provider attribution.

On top of that vocabulary sits the service: the adapter registry with its
`llm/adapters-updated` notice, the interceptable `llm/stream` call, the
configurable-provider directory, model discovery, the abstract adapter, and
LLM-ERROR.  Adapters alone translate provider wire messages; nothing here knows
a provider or performs I/O, and the attachment store and filesystem are reached
through two generic-function seams rather than a dependency.  The original's
`invariant.ts` is not ported, its mechanism being a diagnostics service this
port does not have.

The original's interfaces have no runtime presence, so each is a plist here and
the accessors are what a reader uses in place of a property read; see the source
file headers for the shapes and for every deliberate difference."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.util.values" "eikonal.harness.util.crypto"
               "eikonal.harness.util.timeout" "eikonal.harness.util.json" "cordis"
               "schemastery" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "typed-content")
                             (:file "typed-stream")
                             (:file "message")
                             (:file "typed-message")
                             (:file "error")
                             (:file "adapter-failure")
                             (:file "content")
                             (:file "tool-updates")
                             (:file "assembler")
                             (:file "assistant-stream")
                             (:file "retry-policy")
                             (:file "call-config")
                             (:file "api-key")
                             (:file "attribution")
                             (:file "service"))))
  :in-order-to ((test-op (test-op "eikonal.harness.llm.llm/tests"))))

(defsystem "eikonal.harness.llm.llm/tests"
  :description "FiveAM test suite for the harness LLM Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.llm.llm" "cordis" "eikonal.harness.util.timeout" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "message")
                             (:file "typed-message")
                             (:file "typed-content")
                             (:file "typed-stream")
                             (:file "content")
                             (:file "tool-updates")
                             (:file "assembler")
                             (:file "assistant-stream")
                             (:file "retry-policy")
                             (:file "error")
                             (:file "adapter-failure")
                             (:file "call-config")
                             (:file "api-key")
                             (:file "attribution")
                             (:file "service")
                             (:file "topology"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.llm.llm/tests '#:run-tests)))
