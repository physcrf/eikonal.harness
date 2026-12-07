;;;; suite.lisp --- the shared time vocabulary's cases
;;;;
;;;; Port of `instant.spec.ts' (the half this port carries).

(in-package #:eikonal.harness.util.time/tests)

(def-suite time-suite
  :description "Instants, the canonical UTC profile, and local calendar fields.")

(in-suite time-suite)

;;; ---------------------------------------------------------------------------
;;; Offset instants
;;; ---------------------------------------------------------------------------

(test reads-a-z-instant-as-its-utc-epoch
  (is (= 1772937000000 (accepted-epoch (parse-offset-instant "2026-03-08T02:30:00Z"))))
  ;; The epoch is the calendar arithmetic's answer, so pin one well-known reading.
  (is (= 0 (accepted-epoch (parse-offset-instant "1970-01-01T00:00:00Z")))))

(test subtracts-a-numeric-offset-from-the-written-wall-clock
  (let ((wall-clock 1772937000000))
    (is (= (- wall-clock (* 8 3600000))
           (accepted-epoch (parse-offset-instant "2026-03-08T02:30:00+08:00"))))
    (is (= (+ wall-clock (* 11 1800000))
           (accepted-epoch (parse-offset-instant "2026-03-08T02:30:00-05:30"))))))

(test normalizes-an-optional-fraction-to-milliseconds
  (is (= 500 (mod (accepted-epoch (parse-offset-instant "2026-03-08T02:30:00.5Z")) 1000)))
  (is (= 250 (mod (accepted-epoch (parse-offset-instant "2026-03-08T02:30:00.25Z")) 1000)))
  (is (= 123 (mod (accepted-epoch (parse-offset-instant "2026-03-08T02:30:00.123Z")) 1000))))

(test distinguishes-malformed-text-from-a-refused-field
  (is (eq :not-rfc3339 (rejected-reason (parse-offset-instant "2026-3-08T02:30:00Z"))))
  (is (eq :not-rfc3339 (rejected-reason (parse-offset-instant "2026-03-08 02:30:00Z"))))
  (is (eq :not-rfc3339 (rejected-reason (parse-offset-instant "2026-03-08T02:30:00.1234Z"))))
  (is (eq :out-of-range (rejected-reason (parse-offset-instant "0000-03-08T02:30:00Z"))))
  (is (eq :out-of-range (rejected-reason (parse-offset-instant "2026-03-08T24:00:00Z"))))
  (is (eq :out-of-range (rejected-reason (parse-offset-instant "2026-03-08T02:60:00Z"))))
  (is (eq :out-of-range (rejected-reason (parse-offset-instant "2026-03-08T02:30:60Z"))))
  (is (eq :not-a-calendar-date (rejected-reason (parse-offset-instant "2026-02-30T02:30:00Z"))))
  (is (eq :not-a-calendar-date (rejected-reason (parse-offset-instant "2025-02-29T02:30:00Z"))))
  (is (eq :invalid-numeric-offset (rejected-reason (parse-offset-instant "2026-03-08T02:30:00-00:00"))))
  (is (eq :invalid-numeric-offset (rejected-reason (parse-offset-instant "2026-03-08T02:30:00+24:00")))))

(test accepts-a-leap-day-in-a-leap-year
  (is (eq :accepted (getf (parse-offset-instant "2024-02-29T02:30:00Z") :kind))))

;;; ---------------------------------------------------------------------------
;;; Local calendar fields
;;; ---------------------------------------------------------------------------

(test reads-exact-calendar-fields-and-normalizes-an-absent-fraction
  (let ((time (getf (parse-local-calendar "2026-03-08" "02:30:00") :time)))
    (is (= 2026 (local-calendar-time-year time)))
    (is (= 3 (local-calendar-time-month time)))
    (is (= 8 (local-calendar-time-day time)))
    (is (= 2 (local-calendar-time-hour time)))
    (is (= 30 (local-calendar-time-minute time)))
    (is (= 0 (local-calendar-time-second time)))
    (is (= 0 (local-calendar-time-millisecond time))))
  (is (= 500 (local-calendar-time-millisecond
              (getf (parse-local-calendar "2026-03-08" "02:30:00.5") :time)))))

(test distinguishes-malformed-calendar-text-from-an-out-of-range-field
  (is (eq :malformed (rejected-reason (parse-local-calendar "2026-3-08" "02:30:00"))))
  (is (eq :malformed (rejected-reason (parse-local-calendar "2026-03-08" "2:30:00"))))
  (is (eq :malformed (rejected-reason (parse-local-calendar "2026-03-08" "02:30:00.1234"))))
  (is (eq :out-of-range (rejected-reason (parse-local-calendar "0000-03-08" "02:30:00"))))
  (is (eq :out-of-range (rejected-reason (parse-local-calendar "2026-03-08" "24:00:00"))))
  (is (eq :not-a-calendar-date (rejected-reason (parse-local-calendar "2026-02-30" "02:30:00")))))

;;; ---------------------------------------------------------------------------
;;; The canonical profile
;;; ---------------------------------------------------------------------------

(test accepts-only-the-canonical-four-digit-year-profile
  (is (= 1772937000000 (accepted-epoch (four-digit-year-epoch "2026-03-08T02:30:00.000Z"))))
  (is (eq :not-rfc3339 (rejected-reason (four-digit-year-epoch "2026-03-08T02:30:00Z"))))
  (is (eq :not-rfc3339 (rejected-reason (four-digit-year-epoch "2026-03-08T02:30:00.000z"))))
  (is (eq :not-rfc3339 (rejected-reason (four-digit-year-epoch "2026-03-08T02:30:00.000+00:00"))))
  (is (eq :not-rfc3339 (rejected-reason (four-digit-year-epoch "0000-01-01T00:00:00.000Z"))))
  (is (eq :not-a-calendar-date (rejected-reason (four-digit-year-epoch "2026-02-30T00:00:00.000Z")))))

(test formats-and-recognizes-the-bounds
  (is (string= "0001-01-01T00:00:00.000Z"
               (format-four-digit-year-instant +min-four-digit-year-ms+)))
  (is (string= "9999-12-31T23:59:59.999Z"
               (format-four-digit-year-instant +max-four-digit-year-ms+)))
  (is (null (format-four-digit-year-instant (1- +min-four-digit-year-ms+))))
  (is (null (format-four-digit-year-instant (1+ +max-four-digit-year-ms+))))
  (is (is-four-digit-year-instant 0))
  (is (not (is-four-digit-year-instant 1.5))))

(test formatting-round-trips-through-the-canonical-reader
  (dolist (epoch (list +min-four-digit-year-ms+ 0 1772937000000 +max-four-digit-year-ms+))
    (let ((text (format-four-digit-year-instant epoch)))
      (is (string= text (format-four-digit-year-instant
                         (accepted-epoch (four-digit-year-epoch text))))))))

(test the-calendar-arithmetic-matches-known-dates
  (is (= 0 (accepted-epoch (parse-offset-instant "1970-01-01T00:00:00Z"))))
  (is (= 1709164800000 (accepted-epoch (parse-offset-instant "2024-02-29T00:00:00Z"))))
  (is (= -62135596800000 (accepted-epoch (parse-offset-instant "0001-01-01T00:00:00Z"))))
  (is (= 253402300799999 (accepted-epoch (parse-offset-instant "9999-12-31T23:59:59.999Z")))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests time-suite "Harness shared time vocabulary port")


(defun eikonal.harness.util.timeout/tests::run-tests ()
  "Run the timeout and time suites."
  (let ((timeout (run 'eikonal.harness.util.timeout/tests::timeout-suite))
        (time (run 'eikonal.harness.util.timeout/tests::time-suite)))
    (explain! timeout)
    (explain! time)
    (unless (and (results-status timeout) (results-status time))
      (error "timeout/time tests failed."))))
