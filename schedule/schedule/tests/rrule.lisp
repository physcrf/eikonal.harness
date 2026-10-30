;;;; rrule.lisp --- the RRULE timing

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun rrule-text (lines)
  (format nil "~{~a~^~%~}" lines))

(defun rrule-rule (lines)
  (parse-rrule (rrule-text lines)))

(defun epoch-of (instant)
  (parse-offset-instant instant))

(defun next-of (text instant)
  (let ((next (rrule-next-occurrence (rrule-rule text) (epoch-of instant))))
    (and next (format-offset-instant next))))

(test daily-rule-advances-by-its-interval
  (is (equal "2026-10-31T09:00:00.000Z"
             (next-of (list "DTSTART:20261030T090000Z" "RRULE:FREQ=DAILY")
                      "2026-10-30T09:00:00.000Z")))
  ;; INTERVAL skips a day per step.
  (is (equal "2026-11-01T09:00:00.000Z"
             (next-of (list "DTSTART:20261030T090000Z" "RRULE:FREQ=DAILY;INTERVAL=2")
                      "2026-10-30T09:00:00.000Z"))))

(test weekly-byday-walks-the-week-then-jumps-the-interval
  (let ((text (list "DTSTART:20261026T090000Z" "RRULE:FREQ=WEEKLY;BYDAY=MO,WE;INTERVAL=2")))
    ;; 2026-10-26 is a Monday.
    (is (equal "2026-10-28T09:00:00.000Z" (next-of text "2026-10-26T09:00:00.000Z")))
    ;; After Wednesday the next hit is the Monday two weeks out.
    (is (equal "2026-11-09T09:00:00.000Z" (next-of text "2026-10-28T09:00:00.000Z")))))

(test monthly-skips-a-month-without-its-day
  (is (equal "2026-03-31T10:00:00.000Z"
             (next-of (list "DTSTART:20260131T100000Z" "RRULE:FREQ=MONTHLY")
                      "2026-01-31T10:00:00.000Z"))))

(test yearly-skips-a-leap-day-outside-a-leap-year
  (is (equal "2028-02-29T00:00:00.000Z"
             (next-of (list "DTSTART:20240229T000000Z" "RRULE:FREQ=YEARLY")
                      "2024-02-29T00:00:00.000Z"))))

(test count-and-until-end-the-rule
  ;; Three daily hits starting 2026-10-30: 30, 31, 11-01.
  (let ((text (list "DTSTART:20261030T090000Z" "RRULE:FREQ=DAILY;COUNT=3")))
    (is (equal "2026-11-01T09:00:00.000Z" (next-of text "2026-10-31T09:00:00.000Z")))
    (is (null (next-of text "2026-11-01T09:00:00.000Z"))))
  ;; UNTIL is inclusive, so 11-02 still fires and 11-03 does not.
  (let ((text (list "DTSTART:20261030T090000Z" "RRULE:FREQ=DAILY;UNTIL=20261102T090000Z")))
    (is (equal "2026-11-02T09:00:00.000Z" (next-of text "2026-11-01T09:00:00.000Z")))
    (is (null (next-of text "2026-11-02T09:00:00.000Z")))))

(test fixed-offset-dtstart-is-converted-to-the-instant
  (is (equal "2026-10-31T01:00:00.000Z"
             (next-of (list "DTSTART;TZID=+08:00:20261030T090000"
                            "RRULE:FREQ=DAILY")
                      "2026-10-30T01:00:00.000Z"))))

(test malformed-rules-are-refused
  (flet ((code-of (&rest lines)
           (handler-case (progn (rrule-rule lines) nil)
             (schedule-input-error (condition) (schedule-input-error-code condition)))))
    (is (eq :invalid-rule (code-of "DTSTART:20261030T090000Z")))
    (is (eq :invalid-rule (code-of "DTSTART:20261030T090000Z" "RRULE:FREQ=SECONDLY")))
    (is (eq :invalid-rule (code-of "DTSTART:20261030T090000Z"
                                   "RRULE:FREQ=MONTHLY;BYDAY=MO")))
    (is (eq :invalid-rule (code-of "DTSTART:20261330T090000Z" "RRULE:FREQ=DAILY")))
    (is (eq :invalid-rule (code-of "DTSTART:20261030T090000Z"
                                   "RRULE:FREQ=DAILY;INTERVAL=0")))
    (is (eq :invalid-time-zone
            (code-of "DTSTART;TZID=Asia/Shanghai:20261030T090000"
                     "RRULE:FREQ=DAILY")))))

(test an-rrule-record-resolves-its-next-occurrence
  (let ((record (list :kind :rrule
                      :rrule (format nil "DTSTART:20261030T090000Z~%RRULE:FREQ=DAILY")
                      :scheduled-at "2026-10-30T09:00:00.000Z")))
    (let ((occurrence (resolve-recurring-occurrence record
                                                    (epoch-of "2026-10-30T09:00:00.000Z"))))
      (is (equal "2026-10-30T09:00:00.000Z" (getf occurrence :occurrence-at)))
      (is (equal "2026-10-31T09:00:00.000Z" (getf occurrence :next-scheduled-at))))))
