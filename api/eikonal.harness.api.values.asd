(defsystem "eikonal.harness.api.values"
  :description "Value accessors a host keeps in hand, split out of the entry API"
  :long-description
  "RH2.4 split the embedding surface into entries (eikonal.harness.api: the
original ten plus HN1.1's driver/turn/session entries) and the values a host
keeps in hand.  This system is the second half: plain wrappers over native
readers and operations, service-name constants, request-event symbols, and the
error condition classes, with no entry point of its own."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.attachment"
               "eikonal.harness.native.compaction-basic"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.host"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.goal"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.commands"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.subagent"
               "eikonal.harness.native.token-meter"
               "eikonal.harness.native.llm-deepseek"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.workflow"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.workspace")
  :serial t
  :components ((:module "values/src"
                :serial t
                :components ((:file "package")
                             (:file "values")))))
