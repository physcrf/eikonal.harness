(defsystem "eikonal.harness.native.web.tests"
  :description "FiveAM suite for the native web search/fetch seam"
  :depends-on ("eikonal.harness.native.web"
               "eikonal.harness.native.host"
               "eikonal.harness.native.llm"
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
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.web/tests '#:run-tests)))
