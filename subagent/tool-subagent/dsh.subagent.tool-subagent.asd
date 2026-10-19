(defsystem "dsh.subagent.tool-subagent"
  :description "Common Lisp port of the model-facing subagent delegation tool"
  :long-description
  "Port of @deepseek-ai/dsh-tool-subagent from TypeScript to Common Lisp.

One configured `subagents' provider becomes one model-facing tool: a foreground
call waits for the child and answers its output, a one-shot background call
registers a job, and a continuable call answers a durable child id.  The provider's
lifecycle decides whether the tool exists at all and which conversation wording its
schema carries.

The model-selection-enabled half is here too: `list-models.ts' is the
`list_subagent_models' discovery tool, and `model-selection-settings.ts' is the
Host settings service a Session samples.  A composition that asks for
`modelSelectionSettings' therefore needs that service mounted in the Host scope, and
one that does not is refused at load rather than silently served a definition
without selection.  `invariant.ts' is not ported, which is this checkout's
convention for the `@deepseek-ai/dsh-invariants' companions."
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
               "dsh.settings.settings"
               "dsh.subagent.subagent"
               "dsh.preset.agent-preset-registry"
               "dsh.util.json"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "model-selection")
                             (:file "model-selection-state")
                             (:file "list-models")
                             (:file "model-selection-settings")
                             (:file "preset-selection")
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
               "dsh.settings.settings"
               "dsh.subagent.subagent"
               "dsh.test-support.agent-loop-testkit"
               "dsh.util.timeout"
               "dsh.preset.agent-preset-registry"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "model-selection")
                             (:file "list-models")
                             (:file "model-selection-settings")
                             (:file "preset-selection")
                             (:file "tool"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.subagent.tool-subagent/tests '#:run-tests)))
