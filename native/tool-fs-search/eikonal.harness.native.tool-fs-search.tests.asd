(defsystem "eikonal.harness.native.tool-fs-search.tests"
  :description "FiveAM test suite for the native filesystem discovery tools"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.test-support"
               "eikonal.harness.native.spill"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "presentation")
                             (:file "tools")
                             (:file "load-path")
                             (:file "integration"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-fs-search/tests '#:run-tests)))
