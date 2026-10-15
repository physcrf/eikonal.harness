(defsystem "dsh.subagent.subagent-codex"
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
`dsh.sdk.protocol' transport, where a request blocks on a completion instead of
answering a promise."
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
                             (:file "wire")
                             (:file "run")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.subagent.subagent-codex/tests"))))

(defsystem "dsh.subagent.subagent-codex/tests"
  :description "FiveAM test suite for the Codex subagent backend port"
  :depends-on ("dsh.subagent.subagent-codex"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.jobs.jobs"
               "dsh.sdk.protocol"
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
             (symbol-call '#:dsh.subagent.subagent-codex/tests '#:run-tests)))
