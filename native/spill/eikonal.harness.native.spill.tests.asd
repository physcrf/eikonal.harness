(defsystem "eikonal.harness.native.spill.tests"
  :description "FiveAM suite for the native transcript spill policy"
  :depends-on ("eikonal.harness.native.spill"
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
                             (:file "spill"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.spill/tests '#:run-tests)))
