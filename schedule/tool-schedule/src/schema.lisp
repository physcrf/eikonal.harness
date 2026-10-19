;;;; schema.lisp --- the four Schedule tools' parameter maps
;;;;
;;;; Port of `CREATE_DESCRIPTION', `LIST_DESCRIPTION', `DELETE_DESCRIPTION',
;;;; `UPDATE_DESCRIPTION', and `SELECTOR_PARAMETERS' in
;;;; `packages/schedule/tool-schedule/src/index.ts'.
;;;;
;;;; The maps are keyword plists the port's `DEFINE-TOOL' compiles: a field's keys are
;;;; `:type', `:description', `:required', and — for an object — `:properties'.

(in-package #:eikonal.harness.schedule.tool-schedule)

(defparameter +create-description+
  "Schedule a reminder for a future time. Choose exactly one timing parameter."
  "The create tool's description.")

(defparameter +list-description+
  "List the reminders scheduled in this session."
  "The list tool's description.")

(defparameter +delete-description+
  "Delete one reminder by id."
  "The delete tool's description.")

(defparameter +update-description+
  "Change one reminder's name, instruction, or timing in place."
  "The update tool's description.")

(defparameter +title-parameter-description+
  (format nil "Name the user will see in the reminder list. At most ~a characters; do not include execution details such as frequency, dates, or times."
          +max-title-length+)
  "The title parameter's description.")

(defun selector-parameters ()
  "The six timing parameters `schedule_create' and `schedule_update' share."
  (list
   :every-seconds
   (list :type "number"
         :description (format nil "Fixed-rate interval in whole seconds, at least ~a, aligned to the creation time."
                              +min-every-interval-seconds+))
   :daily
   (list :type "object" :additional-properties nil
         :description "Every day at a local time."
         :properties (list :time (list :type "string" :required t
                                       :description "HH:mm:ss with optional 1-3 fractional digits.")
                           :time-zone (list :type "string" :required t
                                            :description "UTC or IANA Area/Location.")))
   :weekly
   (list :type "object" :additional-properties nil
         :description "On the given weekdays at a local time."
         :properties (list :time (list :type "string" :required t
                                       :description "HH:mm:ss with optional 1-3 fractional digits.")
                           :time-zone (list :type "string" :required t
                                            :description "UTC or IANA Area/Location.")
                           :weekdays (list :type "array" :required t
                                           :description "ISO weekdays, Monday 1 through Sunday 7, without repetitions."
                                           :items (list :type "integer"))))
   :cron
   (list :type "object" :additional-properties nil
         :description "Five-field Vixie cron expression in a time zone."
         :properties (list :expression (list :type "string" :required t
                                             :description "minute hour day-of-month month day-of-week.")
                           :time-zone (list :type "string" :required t
                                            :description "UTC or IANA Area/Location.")))
   :at
   (list :description "Absolute target: an RFC 3339 date-time with offset, or a local date, time, and time_zone."
         :one-of (vector (list :type "string")
                         (list :type "object" :additional-properties nil
                               :properties (list :date (list :type "string" :required t)
                                                 :time (list :type "string" :required t)
                                                 :time-zone (list :type "string" :required t)))))))

(defun create-parameters ()
  "`schedule_create''s parameter map."
  (append (list :prompt (list :type "string" :required t
                              :description "Reminder content to present when the target becomes due.")
                :title (list :type "string" :required t
                             :description +title-parameter-description+)
                :after-seconds (list :type "number"
                                     :description "Delay in whole seconds."))
          (selector-parameters)))

(defun update-parameters ()
  "`schedule_update''s parameter map."
  (append (list :id (list :type "string" :required t
                          :description "Id of the reminder to change.")
                :title (list :type "string"
                             :description +title-parameter-description+)
                :prompt (list :type "string"
                              :description "Reminder content to present when the target becomes due."))
          (selector-parameters)))

(defun list-parameters ()
  "`schedule_list' takes no parameters."
  '())

(defun delete-parameters ()
  "`schedule_delete''s parameter map."
  (list :id (list :type "string" :required t
                  :description "Id of the reminder to delete.")))
