(defsystem "eikonal.harness.native.workspace.tests"
  :description "FiveAM suite for the native workspace service"
  :depends-on ("eikonal.harness.native.workspace"
               "eikonal.harness.native.host"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.workspace-path"
               "cosmokit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.workspace/tests '#:run-tests)))
