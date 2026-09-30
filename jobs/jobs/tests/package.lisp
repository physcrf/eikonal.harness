;;;; package.lisp --- package definition for the test suite

(defpackage #:dsh.jobs.jobs/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.jobs.jobs
                #:+jobs-service-name+
                #:job-registry
                #:job-registry-start
                #:job-registry-list
                #:job-registry-get
                #:job-registry-read
                #:job-registry-kill
                #:job-registry-wait
                #:job-registry-on-job-done
                #:job-registry-on-jobs-changed
                #:job-registry-attach-controller
                #:job-snapshot-id
                #:job-snapshot-status
                #:job-read-text
                #:job-start-kind
                #:job-start-run
                #:make-job-completion)
  (:export #:run-tests))