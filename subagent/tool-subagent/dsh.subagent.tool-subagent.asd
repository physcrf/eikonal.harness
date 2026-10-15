(defsystem "dsh.subagent.tool-subagent"
  :description "Common Lisp port of the model-facing subagent delegation tool"
  :long-description
  "Port of @deepseek-ai/dsh-tool-subagent from TypeScript to Common Lisp.

One configured `subagents' provider becomes one model-facing tool: a foreground
call waits for the child and answers its output, a one-shot background call
registers a job, and a continuable call answers a durable child id.  The provider's
lifecycle decides whether the tool exists at all and which conversation wording its
schema carries.

The model-selection-enabled half of the upstream package — `list-models.ts' and
`model-selection-settings.ts' — arrives with its own batch; the policy plumbing
(the durable projection, the request resolution, and the route preflight) is here,
because the fixed-route definition consults all three.  A deployment that asks for
`modelSelectionSettings' is refused at load rather than silently served a
definition without selection, and `invariant.ts' is not ported, which is this
checkout's convention for the `@deepseek-ai/dsh-invariants' companions."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.system-prompt"
               "dsh.core.tools"
               "dsh.jobs.jobs"
               "dsh.llm.llm"
               "dsh.session.session-projection"
               "dsh.subagent.subagent"
               "dsh.util.json"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "model-selection")
                             (:file "model-selection-state")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.subagent.tool-subagent/tests"))))

(defsystem "dsh.subagent.tool-subagent/tests"
  :description "FiveAM test suite for the subagent delegation tool port"
  :depends-on ("dsh.subagent.tool-subagent"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.system-prompt"
               "dsh.core.tools"
               "dsh.jobs.jobs"
               "dsh.jobs.jobs-local"
               "dsh.jobs.tool-jobs"
               "dsh.session.session-projection"
               "dsh.subagent.subagent"
               "dsh.test-support.agent-loop-testkit"
               "dsh.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "model-selection")
                             (:file "tool"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.subagent.tool-subagent/tests '#:run-tests)))
