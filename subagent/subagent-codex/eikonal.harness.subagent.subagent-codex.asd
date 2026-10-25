(defsystem "eikonal.harness.subagent.subagent-codex"
  :description "Common Lisp port of the Codex app-server subagent backend"
  :long-description
  "Port of @deepseek-ai/dsh-subagent-codex from TypeScript to Common Lisp.

A profile-named one-shot subagent provider: each accepted run spawns a fresh Codex
app-server through the subprocess seam in the delegating Session's workspace,
performs the app-server handshake, creates one ephemeral thread, submits the task
as one turn, and publishes the run only after the thread exists.  The child is out
of process, so the provider advertises no parent-enforced start capabilities.

Two port-local differences are recorded in the file headers: the app-server command
and its arguments are configuration (this port has no npm package graph to read the
package-local wrapper path from), and the codex wire speaks over the ported
`eikonal.harness.sdk.protocol' transport, where a request blocks on a completion instead of
answering a promise."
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
                             (:file "wire")
                             (:file "run")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.subagent.subagent-codex/tests"))))

(defsystem "eikonal.harness.subagent.subagent-codex/tests"
  :description "FiveAM test suite for the Codex subagent backend port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.subagent.subagent-codex"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.jobs.jobs"
               "eikonal.harness.sdk.protocol"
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
             (symbol-call '#:eikonal.harness.subagent.subagent-codex/tests '#:run-tests)))
