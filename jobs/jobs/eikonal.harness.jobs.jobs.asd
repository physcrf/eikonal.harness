(defsystem "eikonal.harness.jobs.jobs"
  :description "Common Lisp port of the harness background-job registry seam"
  :long-description
  "Port of @deepseek-ai/dsh-jobs from TypeScript to Common Lisp.

JOB-REGISTRY is the seam's one abstract service, registered as the `jobs' service.
It owns the contract for job ids, session-scoped access, lifecycle state,
completion listeners, and owner cleanup, while producers retain their execution
resources; the process-local registry lives in EIKONAL.HARNESS.JOBS.JOBS-LOCAL.

The components load in the order PACKAGE, ERRORS, VOCABULARY, COMPLETION, INDEX.
VOCABULARY is `types.ts' and `brand.ts'; COMPLETION is the synchronous stand-in
for a producer's `done' promise; INDEX is the seam.

`@deepseek-ai/dsh-brand' and `@deepseek-ai/dsh-invariants' are recorded as not
ported throughout this repository: the brand is a compile-time phantom type with
no runtime counterpart, and the invariants service is a diagnostics layer this
port omits.  JOBID is therefore a plain string and `invariant.ts' has no
counterpart."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "vocabulary")
                             (:file "archive-admission")
                             (:file "completion")
                             (:file "events")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.jobs.jobs/tests"))))

(defsystem "eikonal.harness.jobs.jobs/tests"
  :description "FiveAM test suite for the job-registry seam port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.jobs.jobs"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service")
                             (:file "events"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.jobs.jobs/tests '#:run-tests)))
