(defsystem "eikonal.harness.native.tool-working-directory.tests"
  :description "FiveAM suite for the native working-directory tool"
  :depends-on ("eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.native.system-prompt"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-working-directory"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-working-directory/tests '#:run-tests)))
