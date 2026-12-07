(defsystem "eikonal.harness.native.shell.tests"
  :description "FiveAM suite for the native bash execution seam"
  :depends-on ("eikonal.harness.native.shell"
               "eikonal.harness.native.host"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "cosmokit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service")
                             (:file "render"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.shell/tests '#:run-tests)))
