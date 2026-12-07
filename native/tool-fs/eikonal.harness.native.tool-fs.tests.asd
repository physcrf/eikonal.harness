(defsystem "eikonal.harness.native.tool-fs.tests"
  :description "FiveAM test suite for the native model-facing filesystem tools"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support" "eikonal.harness.native.tool-bundle"

               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.fs-observation"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.fs"
               "eikonal.harness.fs.fs-patch"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.test-support"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.attachment"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "patch-plan")
                             (:file "render")
                             (:file "diff")
                             (:file "error")
                             (:file "tools")
                             (:file "image")
                             (:file "integration"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-fs/tests '#:run-tests)))
