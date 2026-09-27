(defsystem "dsh.core.agent-loop"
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
  :depends-on ("cordis"
               "cosmokit"
               "schemastery"
               "lparallel"
               "dsh.util.values"
               "dsh.util.json"
               "dsh.util.timeout"
               "dsh.util.crypto"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.scope"
               "dsh.core.system-prompt"
               "dsh.core.tools"
               "dsh.settings.settings"
               "dsh.session.session-persistence"
               "dsh.session.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "constants")
                             (:file "errors")
                             (:file "dispatch-pool")
                             (:file "runtime-context")
                             (:file "inbox")
                             (:file "assistant-stream")
                             (:file "tool-calls")
                             (:file "agent")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.core.agent-loop/tests"))))

(defsystem "dsh.core.agent-loop/tests"
  :description "FiveAM test suite for the agent loop port"
  :depends-on ("dsh.core.agent-loop"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.scope"
               "dsh.core.system-prompt"
               "dsh.core.tools"
               "dsh.sandbox.sandbox-policy"
               "dsh.settings.settings"
               "dsh.session.session-persistence"
               "dsh.session.session-projection"
               "dsh.util.timeout"
               "dsh.llm.llm"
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
                             (:file "cancel")
                             (:file "interception")
                             (:file "coverage-edges")
                             (:file "agent-initiator"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.core.agent-loop/tests '#:run-tests)))