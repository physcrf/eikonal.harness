;;;; package.lisp --- package definition for the test suite

(defpackage #:eikonal.harness.jobs.jobs/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.jobs.jobs
                #:+jobs-service-name+
                #:job-registry
                #:job-registry-start
                #:make-job-event-stream
                #:job-events-subscribe
                #:job-events-publish
                #:job-events-dispose
                #:event-matches-p
                #:job-registry-list
                #:job-registry-get
                #:job-registry-read
                #:job-registry-kill
                #:job-registry-wait
                #:job-registry-on-job-done
                #:job-registry-on-jobs-changed
                #:job-registry-attach-controller
                #:running-jobs
                #:job-activity-items
                #:job-snapshot-id
                #:job-snapshot-status
                #:job-read-text
                #:job-start-kind
                #:job-start-run
                #:make-job-completion)
  (:export #:run-tests))
