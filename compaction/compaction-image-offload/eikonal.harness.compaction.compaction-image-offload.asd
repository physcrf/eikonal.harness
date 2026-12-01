(defsystem "eikonal.harness.compaction.compaction-image-offload"
  :description "Common Lisp port of the harness compaction image-offload package"
  :long-description
  "Port of @deepseek-ai/dsh-compaction-image-offload from TypeScript to Common
Lisp.

When an image-capable route fails a request with `IMAGE_OFFLOAD_REQUIRED', the
plugin records one `image/offload' decision selecting the oldest retained input
occurrences and retries through the agent or compaction summary error waterfall.
OFFLOAD-OLDEST-IMAGES selects those occurrences in current model-request order
and records the decision; IMAGE-OFFLOAD-PROJECTION validates and reconstructs it
at the fold boundary (the pure interpreter EIKONAL.HARNESS.CORE.SESSION's
`+message-projection-event-types+' lists `image/offload' for), and
OFFLOAD-MESSAGE-IMAGES applies one durable decision's selected occurrences
immutably.  The plugin mounts the projection on the sessions store and the two
recovery listeners, both effect-scoped to its fiber.

The components load in the order PACKAGE, ERRORS, PROJECT-MESSAGE, PROJECTION,
IMAGE-OFFLOAD, INDEX, which is upstream's order: PROJECTION owns the value
`projection.ts' exports and INDEX is the plugin `index.ts' is.

Three differences from the original: the two recovery decisions are exported
functions a caller can exercise directly (the reading EIKONAL.HARNESS.LLM.LLM-RETRY takes for
its own `agent/request-error' policy); the summary listener's optional
`signal?.throwIfAborted()' is a helper over EIKONAL.HARNESS.UTIL.TIMEOUT's abort signal; and
`error instanceof LlmError' is a TYPEP test.  The original's end-to-end spec cases
drive a full agent-loop harness with `@deepseek-ai/dsh-compaction-basic' and
`@deepseek-ai/dsh-token-meter', so they are not ported here; the two decisions are
exercised directly instead, and the ported-compaction end-to-end cases follow the
backends that make them runnable."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.llm.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "project-message")
                             (:file "projection")
                             (:file "image-offload")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.compaction.compaction-image-offload/tests"))))

(defsystem "eikonal.harness.compaction.compaction-image-offload/tests"
  :description "FiveAM test suite for the compaction image-offload port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.compaction.compaction-image-offload"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.llm.llm"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "projection")
                             (:file "image-offload")
                             (:file "plugin"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.compaction.compaction-image-offload/tests
                          '#:run-tests)))
