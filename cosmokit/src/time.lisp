;;;; time.lisp --- the time constants and the two formatters that have a caller
;;;;
;;;; Port of `vendor/cosmokit/src/time.ts`, minus the members nothing reads.
;;;;
;;;; The whole upstream tree reads exactly two members of the `Time` namespace:
;;;; the console logger exporter renders its timestamp with `Time.template` and
;;;; its inter-message delta with `Time.format`.  Those two, the unit constants
;;;; they are written in terms of, and the digit helper `template` calls are
;;;; what this file carries.
;;;;
;;;; Not ported, with the reason:
;;;;
;;;;   parseTime, parseDate, getDateNumber, fromDateNumber, setTimezoneOffset,
;;;;   getTimezoneOffset
;;;;     No caller anywhere upstream.  `parseDate` is also the one member that
;;;;     would need something invented: it leans on `new Date(string)`'s lenient
;;;;     date parsing and on `toLocaleDateString`, and calendar machinery belongs
;;;;     to `schedule/` rather than here.
;;;;
;;;; The `Time` namespace flattens onto a `time-` prefix, so `Time.format` is
;;;; TIME-FORMAT and `Time.toDigits` is TIME-TO-DIGITS.
;;;;
;;;; NOW-MILLISECONDS is an addition.  The original reaches `Date.now()` as a
;;;; platform global, which every JavaScript caller has and Common Lisp has no
;;;; name for; the exporter's constructor and `template`'s default both need one.
;;;;
;;;; Local time comes from DECODE-UNIVERSAL-TIME with no zone argument rather
;;;; than from a cached offset.  The original caches `getTimezoneOffset()` in a
;;;; module-level variable, which its `setTimezoneOffset` exists to correct;
;;;; with no caller for that setter, asking the host each time is both simpler
;;;; and right across a daylight saving change.

(in-package #:cosmokit)

;;; ---------------------------------------------------------------------------
;;; Units
;;; ---------------------------------------------------------------------------

(defconstant +time-millisecond+ 1
  "One millisecond, the unit every other constant counts.")

(defconstant +time-second+ (* 1000 +time-millisecond+)
  "Milliseconds in a second.")

(defconstant +time-minute+ (* 60 +time-second+)
  "Milliseconds in a minute.")

(defconstant +time-hour+ (* 60 +time-minute+)
  "Milliseconds in an hour.")

(defconstant +time-day+ (* 24 +time-hour+)
  "Milliseconds in a day.")

(defconstant +time-week+ (* 7 +time-day+)
  "Milliseconds in a week.")

;;; ---------------------------------------------------------------------------
;;; The current time
;;; ---------------------------------------------------------------------------

(defun now-milliseconds ()
  "The current Unix time in milliseconds.

`Date.now()`, which the original calls in the console exporter's constructor and
as the default of `Time.template`.  `GET-UNIVERSAL-TIME` counts whole seconds, so
the operating system is asked for the sub-second part; `UNIX-GETTIMEOFDAY`
answers with a success flag ahead of the two time fields, which a real clock
never clears."
  (multiple-value-bind (success seconds microseconds) (sb-unix:unix-gettimeofday)
    (declare (ignore success))
    (+ (* seconds 1000) (floor microseconds 1000))))

;;; ---------------------------------------------------------------------------
;;; Rendering
;;; ---------------------------------------------------------------------------

(defun time-to-digits (source &optional (length 2))
  "SOURCE as a decimal string, padded on the left with zeros to LENGTH.

`source.toString().padStart(length, '0')`.  A value already LENGTH digits wide
is returned as it stands, its sign counting as one of them."
  (format nil "~v,'0d" length source))

(defun %js-round (value)
  "VALUE rounded to the nearest integer, with a half going up.

JavaScript's `Math.round`, which is `floor(value + 1/2)`.  Common Lisp's ROUND
sends a half to the even integer instead, so the two disagree on every half."
  (floor (+ value 1/2)))

(defun time-format (milliseconds)
  "MILLISECONDS as the shortest of the five unit spellings that fits.

The thresholds are the original's, and each sits half a unit below the next one
up, so 23.5 hours already reads as `1d`.  A duration shorter than a second keeps
its own spelling: an integer prints as itself, and a ratio prints the way Common
Lisp prints a ratio rather than as a decimal."
  (let ((magnitude (abs milliseconds)))
    (flet ((unit (size suffix)
             (concatenate 'string
                          (princ-to-string (%js-round (/ milliseconds size)))
                          suffix)))
      (cond ((>= magnitude (- +time-day+ (/ +time-hour+ 2))) (unit +time-day+ "d"))
            ((>= magnitude (- +time-hour+ (/ +time-minute+ 2))) (unit +time-hour+ "h"))
            ((>= magnitude (- +time-minute+ (/ +time-second+ 2))) (unit +time-minute+ "m"))
            ((>= magnitude +time-second+) (unit +time-second+ "s"))
            (t (format nil "~ams" milliseconds))))))

(defun %replace-first (text from to)
  "TEXT with its first occurrence of FROM replaced by TO, or TEXT when absent.

JavaScript's `String.replace` with a string pattern replaces one occurrence, and
the original's template rendering leans on that: the fields are substituted one
at a time, each over the result of the last."
  (let ((position (search from text)))
    (if position
        (concatenate 'string (subseq text 0 position) to
                     (subseq text (+ position (length from))))
        text)))

(defun time-template (template &optional (milliseconds (now-milliseconds)))
  "TEMPLATE with its date fields replaced by MILLISECONDS' local calendar values.

The fields are `yyyy`, `yy`, `MM`, `dd`, `hh`, `mm`, `ss` and `SSS`, substituted
in that order and one occurrence each, which is what the original's chain of
`replace` calls does.  Every replacement is made of digits, so a later field can
never match inside an earlier one's output.

MILLISECONDS is a Unix timestamp, decoded in the host's local zone the way
JavaScript's `getFullYear` and its siblings are."
  (let ((whole (floor milliseconds)))
    (multiple-value-bind (second minute hour date month year)
        (decode-universal-time (+ 2208988800 (floor whole 1000)))
      (let ((digits (princ-to-string year)))
        (reduce (lambda (text field)
                  (%replace-first text (car field) (cdr field)))
                (list (cons "yyyy" digits)
                      ;; slice(2), which is the empty string for a short year
                      (cons "yy" (subseq digits (min 2 (length digits))))
                      (cons "MM" (time-to-digits month))
                      (cons "dd" (time-to-digits date))
                      (cons "hh" (time-to-digits hour))
                      (cons "mm" (time-to-digits minute))
                      (cons "ss" (time-to-digits second))
                      (cons "SSS" (time-to-digits (mod whole 1000) 3)))
                :initial-value template)))))
