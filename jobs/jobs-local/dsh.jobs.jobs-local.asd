(defsystem "dsh.jobs.jobs-local"
  :description "Common Lisp port of the harness process-local background-job registry"
  :long-description
  "Port of @deepseek-ai/dsh-jobs-local from TypeScript to Common Lisp.

LOCAL-JOB-REGISTRY is the process-local provider of the `jobs' capability seam
(DSH.JOBS.JOBS).  It keeps every record in memory, hands out fresh snapshots never
live state, files controllers and listeners into the registering scope so both
admission and completion delivery are owner-relative, and cancels and awaits live
work when an owner or the service is disposed.

The components load in the order PACKAGE, ERRORS, CONFIG, INDEX.  `dsh.core.scope'
supplies the owner-relative layer store, `dsh.core.agent' the live owner a job
belongs to, and `dsh.util.timeout' the bounded wait and its cancellation."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "cosmokit"
               "dsh.jobs.jobs"
               "dsh.core.scope"
               "dsh.core.agent"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "ring")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.jobs.jobs-local/tests"))))

(defsystem "dsh.jobs.jobs-local/tests"
  :description "FiveAM test suite for the process-local job-registry port"
  :depends-on ("dsh.jobs.jobs-local"
               "dsh.jobs.jobs"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.core.scope"
               "dsh.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "jobs"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.jobs.jobs-local/tests '#:run-tests)))