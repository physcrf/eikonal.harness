(defsystem "eikonal.harness.native.tool-jobs"
  :description "The model-facing background-job tools as a native service"
  :long-description
  "P3 migration of jobs/tool-jobs.  The three tool definitions, the completion
notice delivery, the prompt section, and the deployment policy are unchanged; the
job registry, the prompt registry, and the tool registry are constructor-injected
instead of resolved from the context, and the plugin tail becomes a native service
whose activate keeps every disposer and whose deactivate withdraws them in reverse.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.output-retention"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.core.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.jobs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-jobs/tests"))))

(defsystem "eikonal.harness.native.tool-jobs/tests"
  :description "FiveAM suite for the native model-facing background-job tools"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.jobs-testkit"
               "eikonal.harness.native.tool-jobs"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs-local"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-jobs"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-jobs/tests '#:run-tests)))
