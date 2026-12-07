(defsystem "eikonal.harness.native.tool-subagent-control.tests"
  :description "FiveAM test suite for the subagent control tools port"
  :depends-on ("eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.tools"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "control")
                             (:file "list-agents")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-subagent-control/tests '#:run-tests)))
