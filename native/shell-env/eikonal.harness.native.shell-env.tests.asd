(defsystem "eikonal.harness.native.shell-env.tests"
  :description "FiveAM suite for the native shell environment registry"
  :depends-on ("eikonal.harness.native.shell"

               "eikonal.harness.util.test-support"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.shell-env/tests '#:run-tests)))
