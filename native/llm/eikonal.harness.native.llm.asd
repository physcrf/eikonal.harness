(defsystem "eikonal.harness.native.llm"
  :description "The provider-neutral LLM seam as a native service"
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
a provider or performs I/O, and the attachment store and filesystem are
constructor capabilities rather than services this package resolves.

This is the P3 port: LLM-RUNTIME is a plain DEFINE-SERVICE class, not a
`cordis:service'.  The host context and the two structural capabilities arrive
as constructor arguments, ACTIVATE keeps every disposer and DEACTIVATE runs them
in reverse, and the public entry points keep the source's context-first shapes.
The service key LLM, the adapter protocol, and the typed LLM error are shared
with the legacy package: the key is imported and re-exported, the error classes
are imported, and the adapter generics are bridged in both directions so a
legacy provider and a native provider dispatch for either service while the
tree row is staged.  The original's `invariant.ts` is not ported, its mechanism
being a diagnostics service this port does not have.

The original's interfaces have no runtime presence, so each is a plist here and
the accessors are what a reader uses in place of a property read; see the source
file headers for the shapes and for every deliberate difference."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.llm.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json"
               "cordis"
               "schemastery"
               "cl-ppcre")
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.llm/tests"))))

(defsystem "eikonal.harness.native.llm/tests"
  :description "FiveAM test suite for the harness LLM Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.compat"
               "eikonal.harness.test-support.llm-testkit"
               "cordis"
               "eikonal.harness.util.timeout"
               "fiveam")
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
                             (:file "topology")
                             (:file "bridge"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.llm/tests '#:run-tests)))
