(defsystem "eikonal.harness.native.terminal.tests"
  :description "FiveAM test suite for the native PTY session seam"
  :depends-on ("eikonal.harness.native.shell"
               "eikonal.harness.test-support"

               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.terminal/tests '#:run-tests)))
