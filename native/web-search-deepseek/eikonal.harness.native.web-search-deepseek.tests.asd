(defsystem "eikonal.harness.native.web-search-deepseek.tests"
  :description "FiveAM suite for the native DeepSeek web search provider"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.web"

               "eikonal.harness.native.web"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.launch-environment"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.web-search-deepseek/tests '#:run-tests)))
