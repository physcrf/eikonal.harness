(defsystem "dsh.llm.llm"
  :description "Common Lisp port of the harness provider-neutral LLM vocabulary"
  :long-description
  "Port of @deepseek-ai/dsh-llm from TypeScript to Common Lisp, vocabulary and
assembly half.

The canonical provider-neutral message and streaming vocabulary the loop, the
session log, and every plugin share, plus the algorithms over it that do not
need a service: the incremental chunk-to-message assembler, the compact
per-attempt stream and its readers, content projection for files and images,
retry-policy resolution, adapter-failure normalization, the harness error base,
call-config identity, API-key judgement, and provider attribution.

Adapters alone translate provider wire messages; nothing here knows a provider,
performs I/O, or depends on Cordis.  The service half of the original's
`index.ts` — the adapter registry, the interceptable streaming call, model
discovery, and LLM-ERROR — lands separately, as does `invariant.ts`, whose
mechanism is a diagnostics service this port does not have.

The original's interfaces have no runtime presence, so each is a plist here and
the accessors are what a reader uses in place of a property read; see the source
file headers for the shapes and for every deliberate difference."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.util.values" "dsh.util.crypto" "schemastery" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "types")
                             (:file "message")
                             (:file "error")
                             (:file "adapter-failure")
                             (:file "content")
                             (:file "assembler")
                             (:file "assistant-stream")
                             (:file "retry-policy")
                             (:file "call-config")
                             (:file "api-key")
                             (:file "attribution"))))
  :in-order-to ((test-op (test-op "dsh.llm.llm/tests"))))

(defsystem "dsh.llm.llm/tests"
  :description "FiveAM test suite for the harness LLM vocabulary Common Lisp port"
  :depends-on ("dsh.llm.llm" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "message")
                             (:file "content")
                             (:file "assembler")
                             (:file "assistant-stream")
                             (:file "retry-policy")
                             (:file "error")
                             (:file "adapter-failure")
                             (:file "call-config")
                             (:file "api-key")
                             (:file "attribution"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.llm.llm/tests '#:run-tests)))
