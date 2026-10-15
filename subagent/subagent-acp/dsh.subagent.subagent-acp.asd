(defsystem "dsh.subagent.subagent-acp"
  :description "Common Lisp port of the out-of-process ACP subagent backend"
  :long-description
  "Port of @deepseek-ai/dsh-subagent-acp from TypeScript to Common Lisp.

Each accepted run spawns a fresh child ACP agent through the subprocess seam,
initializes the connection, creates one session, submits one prompt, and publishes
the run only after the session exists.  The child has its own process, session,
model, and tools, so the provider advertises no parent-enforced start capabilities.

Upstream speaks ACP through the external `@agentclientprotocol/sdk'; this port
carries its own thin ACP vocabulary over `dsh.sdk.protocol', which already provides
the newline-delimited JSON-RPC endpoint that SDK's stream wrapper and dispatch
shell amount to.  The connection is a peer seam, so its cases drive it
synchronously without pipes, threads, or descriptor lifetimes."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.jobs.jobs"
               "dsh.llm.llm"
               "dsh.sdk.protocol"
               "dsh.subagent.subagent"
               "dsh.subprocess.subprocess"
               "dsh.util.crypto"
               "dsh.util.json"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "acp")
                             (:file "run")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.subagent.subagent-acp/tests"))))

(defsystem "dsh.subagent.subagent-acp/tests"
  :description "FiveAM test suite for the ACP subagent backend port"
  :depends-on ("dsh.subagent.subagent-acp"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.jobs.jobs"
               "dsh.subagent.subagent"
               "dsh.subprocess.subprocess"
               "dsh.util.json"
               "dsh.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.subagent.subagent-acp/tests '#:run-tests)))
