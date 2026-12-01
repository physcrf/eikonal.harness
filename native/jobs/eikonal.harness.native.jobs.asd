(defsystem "eikonal.harness.native.jobs"
  :description "The background-job registry seam as a native service"
  :long-description
  "P3 migration of jobs/jobs.  The lifecycle vocabulary, the snapshot and producer
declarations, the bounded event stream, and the archive-admission helpers are copied
unchanged; the `cordis:defservice' tail becomes JOB-REGISTRY, a plain DEFINE-SERVICE
class that is not a `cordis:service'.  The seam has no service dependency of its own
— the registering context is an explicit argument to ON-JOB-DONE,
ON-JOBS-CHANGED, and ATTACH-CONTROLLER — so the class keeps only the disposer list
its ACTIVATE resets and its DEACTIVATE runs in reverse.  The native service's own
name (its class keyword) is what the adapter's `:provide' alist maps onto the
consumer-visible key.

The completion unit is imported, not copied: JOB-COMPLETION is a structure a
producer constructs and the legacy LOCAL-JOB-REGISTRY provider subscribes to, so the
structure type must be one class under both spellings.

The legacy package stays loaded and is depended on, not copied around: the
consumer-visible +JOBS-SERVICE-NAME+ is imported and re-exported so the tree's
row and every consumer import name one symbol, and the fourteen protocol generics
are specialized on each other's classes at the end of INDEX.LISP in both
directions.  A native consumer is therefore served by the legacy
LOCAL-JOB-REGISTRY the tree still mounts, and a legacy caller is served by a
native registry; the bridge goes away with the legacy package.

The components load in the order PACKAGE, ERRORS, VOCABULARY, ARCHIVE-ADMISSION,
EVENTS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.jobs.jobs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "vocabulary")
                             (:file "archive-admission")
                             (:file "events")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.jobs/tests"))))

(defsystem "eikonal.harness.native.jobs/tests"
  :description "FiveAM test suite for the native job-registry seam"
  :depends-on ("eikonal.harness.native.jobs"
               "eikonal.harness.test-support.jobs-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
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
             (symbol-call '#:eikonal.harness.native.jobs/tests '#:run-tests)))
