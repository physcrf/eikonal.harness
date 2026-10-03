(defsystem "dsh.jobs.tool-jobs"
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
  :depends-on ("cordis"
               "schemastery"
               "dsh.util.json"
               "dsh.util.output-retention"
               "dsh.llm.llm"
               "dsh.core.agent"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.jobs.jobs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.jobs.tool-jobs/tests"))))

(defsystem "dsh.jobs.tool-jobs/tests"
  :description "FiveAM test suite for the model-facing background-job tools port"
  :depends-on ("dsh.jobs.tool-jobs"
               "cordis"
               "dsh.util.json"
               "dsh.util.values"
               "dsh.util.timeout"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.scope"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "dsh.jobs.jobs"
               "dsh.jobs.jobs-local"
               "dsh.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-jobs"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.jobs.tool-jobs/tests '#:run-tests)))