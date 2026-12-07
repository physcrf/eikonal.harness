(defsystem "eikonal.harness.native.tool-subagent.tests"
  :description "FiveAM test suite for the subagent delegation tool port"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs-local"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.subagent"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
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
