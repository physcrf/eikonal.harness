(defsystem "dsh.subagent.subagent-in-process-driver"
  :description "Common Lisp port of the in-process subagent driver"
  :long-description
  "Port of @deepseek-ai/dsh-subagent-in-process-driver from TypeScript to Common
Lisp.  The module is the shared driver for in-process ONE-SHOT subagent
providers: the agent factory's creation transaction owns unpublished setup and
rollback, and after publication the returned run is the one quiescent lifecycle
owner held by the provider's caller.

Continuable children never come through here — the seam's continuation manager
composes and drives them directly — so this driver owns exactly one turn with one
result.

Two port-local differences are recorded in the file headers.  The driver is
synchronous: the agent loop runs a delivered prompt to quiescence inside
`agent-followup', so the run's result is a settled `job-completion' rather than a
pending promise, and `dispose' is a synchronous thunk.  And the descriptor is
appended inside the factory's `setup' window rather than from an
`agent/pre-step' listener, which is where this port's continuation manager
appends its own — the outcome the original is after, before the child's first
request."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.system-prompt"
               "dsh.core.tools"
               "dsh.llm.llm"
               "dsh.jobs.jobs"
               "dsh.subagent.subagent"
               "dsh.util.crypto"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "structured")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.subagent.subagent-in-process-driver/tests"))))

(defsystem "dsh.subagent.subagent-in-process-driver/tests"
  :description "FiveAM test suite for the in-process subagent driver port"
  :depends-on ("dsh.subagent.subagent-in-process-driver"
               "dsh.test-support.agent-loop-testkit"
               "dsh.core.agent-loop"
               "dsh.core.session"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.jobs.jobs"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "driver"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.subagent.subagent-in-process-driver/tests '#:run-tests)))
