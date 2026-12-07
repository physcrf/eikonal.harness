(defsystem "eikonal.harness.native.fs-observation.tests"
  :description "FiveAM suite for the native observed-state gate"
  :depends-on ("eikonal.harness.native.fs"

               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs-observation/tests '#:run-tests)))
