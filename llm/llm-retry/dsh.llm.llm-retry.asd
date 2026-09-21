(defsystem "dsh.llm.llm-retry"
  :description "Common Lisp port of the provider-routed LLM request retry policy"
  :long-description
  "Port of @deepseek-ai/dsh-llm-retry from TypeScript to Common Lisp.

The decision half of provider-routed request recovery.  Given one failed model
request — its route, its failure, and the retry policy the serving registration
captured — it decides whether to delegate the failure downstream or to schedule a
retry, computes the delay (a bounded provider instruction when the provider gave
one, otherwise jittered exponential backoff), records the scheduled wait and the
attempt that follows it, and keeps one retry identity across the whole chain.

The original is a Cordis plugin on the agent loop's `agent/request-error`
extension point, and it reaches a session log and a session projection to count
retries.  This port has neither layer, so the plugin is not ported and the
decision core is the package's surface: RECOVER-REQUEST-ERROR takes an
environment carrying the operations the missing layers would have supplied.  The
session-projection unit, the durable-record invariant companion, the open-step
route lookup, and the plugin's config validator are not ported either; each reason
is in the source file header and in log.md."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.llm.llm" "dsh.util.crypto" "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "retry"))))
  :in-order-to ((test-op (test-op "dsh.llm.llm-retry/tests"))))

(defsystem "dsh.llm.llm-retry/tests"
  :description "FiveAM test suite for the provider-routed retry policy port"
  :depends-on ("dsh.llm.llm-retry" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "retry"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.llm.llm-retry/tests '#:run-tests)))
