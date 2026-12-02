;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.schedule-runtime/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.schedule-runtime
                #:make-host-schedule-runtime
                #:schedule-runtime-tick
                #:schedule-runtime-due-tasks
                #:schedule-runtime-deliver
                #:schedule-runtime-next-target
                #:schedule-runtime-service
                #:make-schedule-runtime-service
                #:schedule-runtime-service-runtime
                #:schedule-runtime-service-store
                #:schedule-runtime-tick-failed
                #:schedule-runtime-tick-failed-cause)
  (:import-from #:eikonal.harness.native.schedule
                #:make-memory-schedule-store
                #:make-host-task
                #:schedule-store-put
                #:schedule-store-get
                #:parse-offset-instant
                #:format-offset-instant)
  (:import-from #:eikonal.harness.native.session
                #:session-create
                #:session-id
                #:session-events
                #:session-append
                #:event-type
                #:event-data)
  (:export #:run-tests #:schedule-runtime-suite))
