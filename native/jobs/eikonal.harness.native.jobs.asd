(defsystem "eikonal.harness.native.jobs"
  :description "The background-job registry seam as a native service"
  :long-description
  "P3 migration of jobs/jobs, and the retirement of the legacy package.  The
lifecycle vocabulary, the snapshot and producer declarations, the bounded event
stream, and the archive-admission helpers are authored here; the
`cordis:defservice' tail becomes JOB-REGISTRY, a plain DEFINE-SERVICE class that
is not a `cordis:service'.  The seam has no service dependency of its own — the
registering context is an explicit argument to ON-JOB-DONE, ON-JOBS-CHANGED, and
ATTACH-CONTROLLER — so the class keeps only the disposer list its ACTIVATE resets
and its DEACTIVATE runs in reverse.  The native service's own name (its class
keyword) is what the adapter's `:provide' alist maps onto the consumer-visible
key.

Every name in the seam is authored here: +JOBS-SERVICE-NAME+, the JOB-COMPLETION
structure and its operations, the condition family, the vocabulary readers, the
event stream, the archive-admission helpers, and the fourteen protocol generics.
The retired EIKONAL.HARNESS.JOBS.JOBS package is no longer a dependency, so there
is one spelling of the key a consumer resolves, the structure a producer settles,
and the operations every registry implements.  The two-way bridge is gone with
the legacy package.

The components load in the order PACKAGE, ERRORS, VOCABULARY, ARCHIVE-ADMISSION,
COMPLETION, EVENTS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.jobs/tests"))))

(defsystem "eikonal.harness.native.jobs/tests"
  :description "FiveAM test suite for the native job-registry seam"
  :depends-on ("eikonal.harness.native.jobs"
               "eikonal.harness.test-support.jobs-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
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
             (symbol-call '#:eikonal.harness.native.jobs/tests '#:run-tests)))
