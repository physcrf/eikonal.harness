;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.schedule.schedule-runtime
  (:use #:cl)
  (:import-from #:eikonal.harness.schedule.schedule
                #:schedule-store-list
                #:schedule-store-get
                #:schedule-store-put
                #:schedule-store-delete
                #:make-memory-schedule-store
                #:make-file-schedule-store
                #:parse-offset-instant
                #:format-offset-instant
                #:parse-rrule
                #:rrule-next-occurrence
                #:resolve-recurring-occurrence
                #:schedule-log-error)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-store-get
                #:session-store-create
                #:session-append
                #:session-id)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:export #:host-schedule-runtime
           #:host-schedule-runtime-store
           #:make-host-schedule-runtime
           #:install-schedule-runtime
           #:schedule-runtime-start
           #:schedule-runtime-stop
           #:schedule-runtime-tick
           #:schedule-runtime-due-tasks
           #:schedule-runtime-deliver
           #:schedule-runtime-next-target
           #:schedule-runtime-error
           #:schedule-runtime-error-message))
