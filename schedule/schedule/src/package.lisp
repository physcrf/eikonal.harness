;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.schedule.schedule
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-parse
                #:json-stringify)
  (:export
   #:+max-title-length+
   #:+min-every-interval-seconds+
   #:+cron-search-horizon-years+
   #:schedule-input-error
   #:schedule-input-error-code
   #:schedule-input-error-message
   #:schedule-log-error
   #:schedule-log-error-message
   #:schedule-title
   #:canonicalize-time-zone
   #:parse-offset-instant
   #:parse-rrule
   #:normalize-timing
   #:make-host-task
   #:host-service-list
   #:host-service-catalog
   #:host-service-view
   #:host-service-create
   #:host-service-edit
   #:+host-list-default-limit+
   #:+host-list-max-limit+
   #:edit-host-task
   #:host-task-active-p
   #:host-task-revision
   #:schedule-store-list
   #:schedule-store-get
   #:schedule-store-put
   #:schedule-store-delete
   #:make-memory-schedule-store
   #:make-file-schedule-store
   #:file-schedule-store
   #:+file-store-version+
   #:+schedule-targets+
   #:+schedule-statuses+
   #:timing-first-target
   #:timing-recurring-p
   #:rrule-next-occurrence
   #:parse-at-input
   #:resolve-local-instant
   #:format-offset-instant
   #:+min-four-digit-year-ms+
   #:+max-four-digit-year-ms+
   #:schedule-log-error-message
   #:validate-every-seconds
   #:resolve-every-occurrence
   #:resolve-recurring-occurrence
   #:folded-schedules
   #:make-folded-schedules
   #:folded-schedules-active
   #:folded-schedules-seen-ids
   #:apply-schedule-changes
   #:fold-schedule-events
   #:allocate-schedule-id
   #:future-instant
   #:create-after-schedule-record
   #:create-at-schedule-record
   #:+schedule-change-version+
   #:js-get #:js-keys
   #:decode-schedule-id #:decode-instant
   #:decode-legacy-schedule-record #:decode-schedule-record #:decode-schedule-change
   ;; the timer driver
   #:schedule-driver
   #:make-schedule-driver
   #:schedule-driver-dispose
   #:schedule-driver-disposed-p
   #:schedule-driver-pass
   #:schedule-driver-loop
   #:schedule-driver-passes
   #:+scheduled-message-framing+
   #:render-reminder-framing
   #:render-recurring-reminder-batch-framing
   #:deliver-due-tasks))
