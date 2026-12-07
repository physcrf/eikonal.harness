(defsystem "eikonal.harness.native.tool-jobs.tests"
  :description "FiveAM suite for the native model-facing background-job tools"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs-local"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-jobs"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-jobs/tests '#:run-tests)))
