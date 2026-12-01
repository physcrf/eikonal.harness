(defsystem "eikonal.harness.jobs.tool-jobs"
  :description "Common Lisp port of the harness model-facing background-job tools"
  :long-description
  "Port of @deepseek-ai/dsh-tool-jobs from TypeScript to Common Lisp.

The model-facing `job_output', `job_list', and `job_kill' tools over the `jobs'
seam, plus the `tool:jobs' prompt section that carries their guidance.  Loading
the plugin attaches the job controller producers require and delivers unreported
completions to the owning agent — injected into a busy owner's next step, or
opening a turn on an idle one under the default `wakeup' delivery, bounded per
owner.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.util.output-retention"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.jobs.jobs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.jobs.tool-jobs/tests"))))

(defsystem "eikonal.harness.jobs.tool-jobs/tests"
  :description "FiveAM test suite for the model-facing background-job tools port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.jobs.tool-jobs"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.jobs.jobs"
               "eikonal.harness.jobs.jobs-local"
               "eikonal.harness.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-jobs"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.jobs.tool-jobs/tests '#:run-tests)))
