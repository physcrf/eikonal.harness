;;;; timing.lisp --- the typed timing a host task stores
;;;;
;;;; Port of `ScheduleTiming`'s seven variants and the first-target computation the
;;;; native `create` path runs (`packages/schedule/schedule/src/domain.ts'),
;;;; reusing the v1 record builders that already validate each selector.
;;;;
;;;; Differences from the original:
;;;;   A plist, not a discriminated class
;;;;     Each timing is `(:kind … plus its own keys)'; `:kind' is the discriminant
;;;;     and the extra keys are exactly the selector's.
;;;;   `:rrule' is computed here
;;;;     The v1 builders do not know RRULE, so the first target comes from
;;;;     PARSE-RRULE and RRULE-NEXT-OCCURRENCE instead.

(in-package #:eikonal.harness.schedule.schedule)

(alexandria:define-constant +timing-kinds+ '(:after :at :every :daily :weekly :cron :rrule)
  :test #'equalp
  :documentation "The seven timing discriminants the host-task model accepts.")

(defun %timing-error (format-string &rest arguments)
  (error 'schedule-input-error
         :code :invalid-rule
         :message (apply #'format nil format-string arguments)))

(defun %timing-keys (timing kind allowed)
  "TIMING's keys checked against ALLOWED for KIND."
  (unless (eq (getf timing :kind) kind)
    (%timing-error "timing kind must be ~s" kind))
  (loop for (key) on timing by #'cddr
        unless (member key (cons :kind allowed) :test #'eq)
          do (%timing-error "timing ~s does not accept ~s" kind key))
  timing)

(defun normalize-timing (timing)
  "TIMING validated and canonicalized, or an `:invalid-rule' SCHEDULE-INPUT-ERROR.

The answer keeps `:kind' first and every selector key, so a caller can store it
without knowing which variant it is."
  (unless (consp timing)
    (%timing-error "timing must be an object"))
  (let ((kind (getf timing :kind)))
    (unless (member kind +timing-kinds+ :test #'eq)
      (%timing-error "timing kind ~s is not one of ~s" kind +timing-kinds+))
    (case kind
      (:after
       (%timing-keys timing :after '(:after-seconds))
       (unless (and (integerp (getf timing :after-seconds))
                    (plusp (getf timing :after-seconds)))
         (%timing-error "after_seconds must be a positive integer"))
       (list :kind :after :after-seconds (getf timing :after-seconds)))
      (:at
       (%timing-keys timing :at '(:at))
       (unless (getf timing :at)
         (%timing-error "at is required"))
       (list :kind :at :at (getf timing :at)))
      (:every
       (%timing-keys timing :every '(:every-seconds))
       (validate-every-seconds (getf timing :every-seconds))
       (list :kind :every :every-seconds (getf timing :every-seconds)))
      (:daily
       (%timing-keys timing :daily '(:time :time-zone))
       (unless (and (getf timing :time) (getf timing :time-zone))
         (%timing-error "daily timing needs time and time_zone"))
       (list :kind :daily :time (getf timing :time) :time-zone (getf timing :time-zone)))
      (:weekly
       (%timing-keys timing :weekly '(:time :time-zone :weekdays))
       (unless (and (getf timing :time) (getf timing :time-zone)
                    (getf timing :weekdays))
         (%timing-error "weekly timing needs time, time_zone, and weekdays"))
       (list :kind :weekly :time (getf timing :time) :time-zone (getf timing :time-zone)
             :weekdays (getf timing :weekdays)))
      (:cron
       (%timing-keys timing :cron '(:expression :time-zone))
       (unless (and (getf timing :expression) (getf timing :time-zone))
         (%timing-error "cron timing needs expression and time_zone"))
       (list :kind :cron :expression (getf timing :expression)
             :time-zone (getf timing :time-zone)))
      (:rrule
       (%timing-keys timing :rrule '(:rrule))
       (unless (stringp (getf timing :rrule))
         (%timing-error "rrule must be a string"))
       ;; Parsing here means a malformed rule fails at validation, not later.
       (parse-rrule (getf timing :rrule))
       (list :kind :rrule :rrule (getf timing :rrule))))))

(defun timing-recurring-p (timing)
  "Whether TIMING repeats after its first target."
  (member (getf timing :kind) '(:every :daily :weekly :cron :rrule) :test #'eq))

(defun %rrule-first-target (rule now)
  "RULE's first occurrence at or after NOW, as an explicit-offset string."
  (let* ((first (- (getf rule :epoch) (* (getf rule :zone) 1000)))
         (target (if (< first now)
                     (rrule-next-occurrence rule now)
                     first)))
    (unless target
      (%timing-error "rrule has no occurrence left"))
    (format-offset-instant target)))

(defun timing-first-target (timing now)
  "The explicit-offset instant TIMING first fires at, from NOW.

NOW is epoch milliseconds.  The selector validators and target computation are the
v1 record builders, so bounds (`at' must be in the future, `every' has a floor) stay
in one place."
  (let ((timing (normalize-timing timing)))
    (case (getf timing :kind)
      (:after
       (getf (create-after-schedule-record "timing" "timing"
                                           (getf timing :after-seconds) now "timing")
             :scheduled-at))
      (:at
       (getf (create-at-schedule-record "timing" "timing" (getf timing :at) now "timing")
             :scheduled-at))
      (:every
       (getf (create-every-schedule-record "timing" "timing"
                                           (getf timing :every-seconds) now "timing")
             :scheduled-at))
      (:daily
       (getf (create-daily-schedule-record "timing" "timing"
                                           (list :time (getf timing :time)
                                                 :time-zone (getf timing :time-zone))
                                           now "timing")
             :scheduled-at))
      (:weekly
       (getf (create-weekly-schedule-record "timing" "timing"
                                            (list :time (getf timing :time)
                                                  :time-zone (getf timing :time-zone)
                                                  :weekdays (getf timing :weekdays))
                                            now "timing")
             :scheduled-at))
      (:cron
       (getf (create-cron-schedule-record "timing" "timing"
                                          (list :expression (getf timing :expression)
                                                :time-zone (getf timing :time-zone))
                                          now "timing")
             :scheduled-at))
      (:rrule
       (%rrule-first-target (parse-rrule (getf timing :rrule)) now)))))
