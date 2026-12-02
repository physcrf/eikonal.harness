(defsystem "eikonal.harness.native.tool-subagent"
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
`modelSelection' therefore needs that service mounted in the Host scope, and
one that does not is refused at load rather than silently served a definition
without selection.  `invariant.ts' is not ported, which is this checkout's
convention for the `@deepseek-ai/dsh-invariants' companions."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.native.config"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.subagent"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads")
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-subagent/tests"))))

(defsystem "eikonal.harness.native.tool-subagent/tests"
  :description "FiveAM test suite for the subagent delegation tool port"
  :depends-on ("eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.native.tool-subagent"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs-local"
               "eikonal.harness.test-support.jobs-testkit"
               "eikonal.harness.native.tool-jobs"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.subagent"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.test-support.subagent-testkit"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.agent-preset-registry"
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
             (symbol-call '#:eikonal.harness.native.tool-subagent/tests '#:run-tests)))
