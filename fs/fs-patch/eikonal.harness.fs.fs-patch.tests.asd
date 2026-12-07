(defsystem "eikonal.harness.fs.fs-patch.tests"
  :description "FiveAM test suite for the patch library port"
  :depends-on ("alexandria"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.fs" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.fs.fs-patch/tests '#:run-tests)))
