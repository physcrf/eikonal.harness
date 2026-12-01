(defsystem "eikonal.harness.llm.llm-retry"
  :description "Common Lisp port of the provider-routed LLM request retry policy"
  :long-description
  "Port of @deepseek-ai/dsh-llm-retry from TypeScript to Common Lisp.

Provider-routed request recovery in two files.  RETRY.LISP is the decision core:
given one failed model request — its route, its failure, and the retry policy the
serving registration captured — it decides whether to delegate the failure
downstream or to schedule a retry, computes the delay (a bounded provider
instruction when the provider gave one, otherwise jittered exponential backoff),
records the scheduled wait and the attempt that follows it, and keeps one retry
identity across the whole chain.  PLUGIN.LISP is the Cordis plugin the original's
`apply` is: it registers the `llmRetry` session projection that counts one route's
retries, listens on `agent/request-error`, hands the decision core the environment
it documents, and aborts its lifetime when the fiber unloads.

The session-projection unit and the plugin's config validator live in PLUGIN.LISP
with the rest of the plugin.  Two parts of the original are not ported: the
durable-record invariant companion, which validates retry records through
`ctx.invariants` and `ctx.sessions`, and the open-step route lookup in
`history.ts`, whose only production caller is that companion.  Each reason is in
the source file headers and in log.md."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.llm.llm"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "retry")
                             (:file "plugin"))))
  :in-order-to ((test-op (test-op "eikonal.harness.llm.llm-retry/tests"))))

(defsystem "eikonal.harness.llm.llm-retry/tests"
  :description "FiveAM test suite for the provider-routed retry policy port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.llm.llm-retry"
               "cordis"
               "schemastery"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.llm.llm"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "retry")
                             (:file "plugin"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.llm.llm-retry/tests '#:run-tests)))
