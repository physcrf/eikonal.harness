(defsystem "eikonal.harness.native.tool-workflow.tests"
  :description "FiveAM suite for the native workflow tool"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.workflow"
               "eikonal.harness.native.workflow-ptc"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "main"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-workflow/tests '#:run-tests)))
