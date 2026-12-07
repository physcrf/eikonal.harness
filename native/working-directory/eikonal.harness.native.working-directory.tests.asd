(defsystem "eikonal.harness.native.working-directory.tests"
  :description "FiveAM suite for the native working-directory service"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.workspace"

               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs"
               "eikonal.harness.test-support"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.test-support"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "working-directory"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.working-directory/tests '#:run-tests)))
