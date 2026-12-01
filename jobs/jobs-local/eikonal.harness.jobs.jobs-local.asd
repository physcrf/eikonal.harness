(defsystem "eikonal.harness.jobs.jobs-local"
  :description "Common Lisp port of the harness process-local background-job registry"
  :long-description
  "Port of @deepseek-ai/dsh-jobs-local from TypeScript to Common Lisp.

LOCAL-JOB-REGISTRY is the process-local provider of the `jobs' capability seam
(EIKONAL.HARNESS.JOBS.JOBS).  It keeps every record in memory, hands out fresh snapshots never
live state, files controllers and listeners into the registering scope so both
admission and completion delivery are owner-relative, and cancels and awaits live
work when an owner or the service is disposed.

The components load in the order PACKAGE, ERRORS, CONFIG, INDEX.  `eikonal.harness.core.scope'
supplies the owner-relative layer store, `eikonal.harness.core.agent' the live owner a job
belongs to, and `eikonal.harness.util.timeout' the bounded wait and its cancellation."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.settings.config"
               "cosmokit"
               "eikonal.harness.jobs.jobs"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "ring")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.jobs.jobs-local/tests"))))

(defsystem "eikonal.harness.jobs.jobs-local/tests"
  :description "FiveAM test suite for the process-local job-registry port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.jobs.jobs-local"
               "eikonal.harness.jobs.jobs"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "jobs"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.jobs.jobs-local/tests '#:run-tests)))
