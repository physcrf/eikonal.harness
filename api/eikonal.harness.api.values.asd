(defsystem "eikonal.harness.api.values"
  :description "Value accessors a host keeps in hand, split out of the entry API"
  :long-description
  "RH2.4 split the embedding surface into entries (eikonal.harness.api: open-session,
run-turn, register-tool, on-event, set-approval-policy, flush-session-store,
approve, checkpoint, define-context-provider, define-tool) and the value accessors
a host uses to read what those entries answered.  This system is the second half:
plain wrappers over native readers, service-name constants, and the error
condition classes, with no entry point of its own."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.host"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.goal"
               "eikonal.harness.native.permission-presets"
               "eikonal.harness.native.plan-mode"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.subagent"
               "eikonal.harness.native.token-meter"
               "eikonal.harness.native.llm-deepseek"
               "eikonal.harness.native.user-questions"
               "eikonal.harness.native.workflow"
               "eikonal.harness.native.tool-bundle")
  :serial t
  :components ((:module "values/src"
                :serial t
                :components ((:file "package")
                             (:file "values")))))
