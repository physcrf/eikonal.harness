(defsystem "eikonal.harness.native.workspace-changes.tests"
  :description "FiveAM test suite for the workspace-changes numstat parser"
  :depends-on ("eikonal.harness.native.workspace" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.workspace-changes/tests '#:run-tests)))
