(defsystem "eikonal.harness.test-support"
  :description "The harness test toolkits, folded into one test-only system"
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host" "eikonal.harness.native.service" "eikonal.harness.native.llm" "eikonal.harness.native.session-projection" "eikonal.harness.native.session" "eikonal.harness.native.system-prompt" "eikonal.harness.native.agent" "eikonal.harness.native.tools" "eikonal.harness.native.agent-loop" "eikonal.harness.native.settings" "eikonal.harness.native.session-persistence" "eikonal.harness.native.tool-executor" "eikonal.harness.native.attachment" "eikonal.harness.native.commands" "eikonal.harness.native.compaction-basic" "eikonal.harness.native.fs" "eikonal.harness.native.goal" "eikonal.harness.native.jobs" "eikonal.harness.native.ptc-runtime" "eikonal.harness.native.sandbox-policy" "eikonal.harness.native.shell" "eikonal.harness.native.skill" "eikonal.harness.native.subagent" "eikonal.harness.native.tool-subagent" "eikonal.harness.native.tool-subagent-control" "eikonal.harness.native.subprocess-local" "eikonal.harness.native.subprocess" "eikonal.harness.native.web")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "llm-testkit-package")
                             (:file "llm-testkit-index")
                             (:file "session-projection-testkit-package")
                             (:file "session-projection-testkit-index")
                             (:file "session-testkit-package")
                             (:file "session-testkit-index")
                             (:file "system-prompt-testkit-package")
                             (:file "system-prompt-testkit-index")
                             (:file "agent-testkit-package")
                             (:file "agent-testkit-index")
                             (:file "tools-testkit-package")
                             (:file "tools-testkit-index")
                             (:file "agent-loop-testkit-package")
                             (:file "agent-loop-testkit-errors")
                             (:file "agent-loop-testkit-inbox")
                             (:file "agent-loop-testkit-index")
                             (:file "commands-testkit-package")
                             (:file "commands-testkit-index")
                             (:file "compaction-testkit-package")
                             (:file "compaction-testkit-index")
                             (:file "fs-testkit-package")
                             (:file "fs-testkit-index")
                             (:file "goal-testkit-package")
                             (:file "goal-testkit-index")
                             (:file "jobs-testkit-package")
                             (:file "jobs-testkit-index")
                             (:file "ptc-runtime-testkit-package")
                             (:file "ptc-runtime-testkit-index")
                             (:file "sandbox-policy-testkit-package")
                             (:file "sandbox-policy-testkit-index")
                             (:file "settings-testkit-package")
                             (:file "settings-testkit-index")
                             (:file "shell-testkit-package")
                             (:file "shell-testkit-index")
                             (:file "skill-testkit-package")
                             (:file "skill-testkit-index")
                             (:file "subagent-testkit-package")
                             (:file "subagent-testkit-index")
                             (:file "subprocess-testkit-package")
                             (:file "subprocess-testkit-index")
                             (:file "web-testkit-package")
                             (:file "web-testkit-index")))))
(defsystem "eikonal.harness.test-support/tests"
  :description "FiveAM suite for the agent-loop test harness port"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.host"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.system-prompt"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "agent-loop-package")
                             (:file "agent-loop-suite")
                             (:file "agent-loop-cases"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.test-support.agent-loop-testkit/tests
                          '#:run-tests)))
