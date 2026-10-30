;;;; timing.lisp --- the typed timing's first target

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun timing-now ()
  (epoch-of "2026-10-30T00:00:00.000Z"))

(defun first-target (timing &optional (now (timing-now)))
  (timing-first-target timing now))

(defun timing-error-code (thunk)
  (handler-case (progn (funcall thunk) nil)
    (schedule-input-error (condition) (schedule-input-error-code condition))))

(test after-timing-adds-its-delay
  (is (equal "2026-10-30T00:01:00.000Z"
             (first-target (list :kind :after :after-seconds 60))))
  (is (eq :invalid-rule
          (timing-error-code (lambda () (first-target (list :kind :after :after-seconds 0)))))))

(test at-timing-keeps-its-instant-and-refuses-the-past
  (is (equal "2026-10-31T12:00:00.000Z"
             (first-target (list :kind :at :at "2026-10-31T12:00:00.000Z"))))
  (is (eq :not-future
          (timing-error-code (lambda ()
                               (first-target (list :kind :at
                                                   :at "2026-10-29T12:00:00.000Z")))))))

(test every-timing-starts-one-interval-out
  (let ((target (first-target (list :kind :every :every-seconds 120))))
    ;; The shipped floor is one minute, so two minutes is accepted.
    (is (equal "2026-10-30T00:02:00.000Z" target)))
  (is (eq :frequency-too-high
          (timing-error-code (lambda () (first-target (list :kind :every :every-seconds 1)))))))

(test daily-and-weekly-timings-resolve-their-next-wall-clock
  (is (equal "2026-10-30T09:00:00.000Z"
             (first-target (list :kind :daily :time "09:00:00" :time-zone "UTC"))))
  ;; 2026-10-30 is a Friday; the next Monday is 2026-11-02.
  (is (equal "2026-11-02T09:00:00.000Z"
             (first-target (list :kind :weekly :time "09:00:00" :time-zone "UTC"
                                  :weekdays #(1))))))

(test cron-timing-finds-the-next-expression-hit
  (is (equal "2026-10-30T09:00:00.000Z"
             (first-target (list :kind :cron :expression "0 9 * * *"
                                 :time-zone "UTC")))))

(test rrule-timing-starts-at-dtstart-or-the-next-occurrence
  ;; DTSTART in the future is the target itself.
  (is (equal "2026-11-01T09:00:00.000Z"
             (first-target (list :kind :rrule
                                 :rrule (format nil "DTSTART:20261101T090000Z~%RRULE:FREQ=DAILY")))))
  ;; A past DTSTART moves to the next occurrence after NOW.
  (is (equal "2026-10-30T09:00:00.000Z"
             (first-target (list :kind :rrule
                                 :rrule (format nil "DTSTART:20261001T090000Z~%RRULE:FREQ=DAILY"))))))

(test malformed-timings-are-refused
  (is (eq :invalid-rule (timing-error-code (lambda () (normalize-timing (list :kind :later))))))
  (is (eq :invalid-rule
          (timing-error-code (lambda ()
                               (normalize-timing (list :kind :after :after-seconds 60 :x 1))))))
  (is (eq :invalid-rule
          (timing-error-code (lambda ()
                               (normalize-timing (list :kind :rrule :rrule "not a rule")))))))

(test recurring-timings-repeat
  (is (not (timing-recurring-p (list :kind :after :after-seconds 60))))
  (is (not (timing-recurring-p (list :kind :at :at "2026-10-31T12:00:00.000Z"))))
  (dolist (timing (list (list :kind :every :every-seconds 120)
                        (list :kind :daily :time "09:00:00" :time-zone "UTC")
                        (list :kind :cron :expression "0 9 * * *" :time-zone "UTC")
                        (list :kind :rrule
                              :rrule (format nil "DTSTART:20261101T090000Z~%RRULE:FREQ=DAILY"))))
    (is (timing-recurring-p (normalize-timing timing)))))
