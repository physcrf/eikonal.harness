(defsystem "eikonal.harness.native.tool-web.tests"
  :description "FiveAM test suite for the native model-facing web tools"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.web"
               "eikonal.harness.native.web-fetch-http"
               "eikonal.harness.native.web-search-deepseek"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-web/tests '#:run-tests)))
