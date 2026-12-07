(defsystem "eikonal.harness.native.tool-bash-persistent.tests"
  :description "FiveAM test suite for the native persistent-bash tool"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.test-support"
               "eikonal.harness.native.terminal"
               "eikonal.harness.native.terminal-bash"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.test-support"
               "eikonal.harness.util.json"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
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
                             (:file "format")
                             (:file "tool")
                             (:file "local"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-bash-persistent/tests '#:run-tests)))
