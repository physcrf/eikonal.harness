(defsystem "eikonal.harness.core.agent-loop"
  :description "Common Lisp port of the concrete agent loop plugin"
  :long-description
  "Port of @deepseek-ai/dsh-agent-loop from TypeScript to Common Lisp.

The concrete agent loop: the driver that owns one session's turns and steps, the
durable inbox it claims input from, the two surface-message projections it keeps
current, the tool-call scheduler one step runs through, and the factory service
that creates, resumes, and tears down agents.

The files land batch by batch.  The projection layer landed first — the system
prompt and runtime-context folds, the inbox projection and its facade, and the
scheduler default.  `src/invariant.ts' is recorded as not ported with the
invariants service."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               "alexandria" "cordis"
               "cosmokit"
               "schemastery"
               "lparallel"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.core.tools"
               "eikonal.harness.native.settings"
               "eikonal.harness.session.session-persistence"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "constants")
                             (:file "errors")
                             (:file "runtime-context")
                             (:file "inbox")
                             (:file "assistant-stream")
                             (:file "tool-calls")
                             (:file "agent")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.core.agent-loop/tests"))))

(defsystem "eikonal.harness.core.agent-loop/tests"
  :description "FiveAM test suite for the agent loop port"
  :depends-on ("eikonal.harness.test-support.agent-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.core.tools"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.settings"
               "eikonal.harness.session.session-persistence"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "runtime-context")
                             (:file "inbox")
                             (:file "assistant-stream")
                             (:file "tool-calls")
                             (:file "agent")
                             (:file "plugin")
                             (:file "tool-order")
                             (:file "request-error")
                             (:file "system-prompt-projection")
                             (:file "settings")
                             (:file "properties")
                             (:file "request-reconstruction")
                             (:file "system-prompt-admission")
                             (:file "request-freeze")
                             (:file "scope-lifecycle")
                             (:file "durable-retention")
                             (:file "cancel")
                             (:file "interception")
                             (:file "coverage-edges")
                             (:file "agent-initiator"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.core.agent-loop/tests '#:run-tests)))
