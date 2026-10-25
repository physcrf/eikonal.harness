(defsystem "eikonal.harness.subagent.subagent-acp"
  :description "Common Lisp port of the out-of-process ACP subagent backend"
  :long-description
  "Port of @deepseek-ai/dsh-subagent-acp from TypeScript to Common Lisp.

Each accepted run spawns a fresh child ACP agent through the subprocess seam,
initializes the connection, creates one session, submits one prompt, and publishes
the run only after the session exists.  The child has its own process, session,
model, and tools, so the provider advertises no parent-enforced start capabilities.

Upstream speaks ACP through the external `@agentclientprotocol/sdk'; this port
carries its own thin ACP vocabulary over `eikonal.harness.sdk.protocol', which already provides
the newline-delimited JSON-RPC endpoint that SDK's stream wrapper and dispatch
shell amount to.  The connection is a peer seam, so its cases drive it
synchronously without pipes, threads, or descriptor lifetimes."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.jobs.jobs"
               "eikonal.harness.llm.llm"
               "eikonal.harness.sdk.protocol"
               "eikonal.harness.subagent.subagent"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "acp")
                             (:file "run")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.subagent.subagent-acp/tests"))))

(defsystem "eikonal.harness.subagent.subagent-acp/tests"
  :description "FiveAM test suite for the ACP subagent backend port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.subagent.subagent-acp"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.jobs.jobs"
               "eikonal.harness.subagent.subagent"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.subagent.subagent-acp/tests '#:run-tests)))
