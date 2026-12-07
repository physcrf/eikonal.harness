(defsystem "eikonal.harness.native.tool-bash.tests"
  :description "FiveAM test suite for the native model-facing bash tool"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.shell-env"
               "eikonal.harness.native.bash-local"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs-local"
               "eikonal.harness.test-support"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "render")
                             (:file "background")
                             (:file "tool")
                             (:file "sandbox")
                             (:file "recording"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-bash/tests '#:run-tests)))
