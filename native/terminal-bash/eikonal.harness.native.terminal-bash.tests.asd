(defsystem "eikonal.harness.native.terminal-bash.tests"
  :description "FiveAM test suite for the native persistent shell PTY backend"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.shell"

               "eikonal.harness.native.service"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads"
               "uiop"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "sanitize")
                             (:file "protocol")
                             (:file "config")
                             (:file "buffer")
                             (:file "session")
                             (:file "backend")
                             (:file "local"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.terminal-bash/tests '#:run-tests)))
