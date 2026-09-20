;;;; time.lisp --- the units and the two formatters

(in-package #:cosmokit/tests)

(in-suite cosmokit-suite)

(test the-units-count-each-other
  (is (= 1 +time-millisecond+))
  (is (= 1000 +time-second+))
  (is (= (* 60 +time-second+) +time-minute+))
  (is (= (* 60 +time-minute+) +time-hour+))
  (is (= (* 24 +time-hour+) +time-day+))
  (is (= (* 7 +time-day+) +time-week+)))

(test now-milliseconds-answers-an-epoch-timestamp
  ;; a plausible epoch reading, which an uptime or a universal time is not
  (let ((now (now-milliseconds)))
    (is (integerp now))
    (is (< 1700000000000 now))
    ;; and it advances rather than counting from a fixed point
    (is (<= now (now-milliseconds)))))

;;; ---------------------------------------------------------------------------
;;; Digits
;;; ---------------------------------------------------------------------------

(test to-digits-pads-on-the-left
  (is (equal "05" (time-to-digits 5)))
  (is (equal "05" (time-to-digits 5 2)))
  (is (equal "005" (time-to-digits 5 3)))
  ;; a value already at least as wide is returned as it stands
  (is (equal "2026" (time-to-digits 2026 2))))

;;; ---------------------------------------------------------------------------
;;; Durations
;;; ---------------------------------------------------------------------------

(test a-duration-shorter-than-a-second-keeps-its-own-spelling
  (is (equal "0ms" (time-format 0)))
  (is (equal "500ms" (time-format 500)))
  (is (equal "999ms" (time-format 999))))

(test a-duration-is-reported-in-the-largest-unit-that-fits
  (is (equal "1s" (time-format +time-second+)))
  (is (equal "1m" (time-format +time-minute+)))
  (is (equal "1h" (time-format +time-hour+)))
  (is (equal "1d" (time-format +time-day+)))
  ;; there is no week spelling: a week is seven days
  (is (equal "7d" (time-format +time-week+))))

(test each-threshold-sits-half-a-unit-below-the-next-one-up
  ;; the threshold itself rounds up into the next unit, and one millisecond less
  ;; stays in the unit below it
  (is (equal "1d" (time-format (- +time-day+ (/ +time-hour+ 2)))))
  (is (equal "23h" (time-format (1- (- +time-day+ (/ +time-hour+ 2))))))
  (is (equal "1h" (time-format (- +time-hour+ (/ +time-minute+ 2)))))
  (is (equal "59m" (time-format (1- (- +time-hour+ (/ +time-minute+ 2))))))
  (is (equal "1m" (time-format (- +time-minute+ (/ +time-second+ 2)))))
  (is (equal "59s" (time-format (1- (- +time-minute+ (/ +time-second+ 2)))))))

(test a-half-goes-up-the-way-javascript-rounds-it
  ;; Common Lisp's ROUND sends a half to the even integer, so it would answer 2
  ;; and 4 here where Math.round answers 3 and 5
  (is (equal "3s" (time-format 2500)))
  (is (equal "5s" (time-format 4500)))
  (is (equal "3m" (time-format 150000))))

(test a-negative-duration-keeps-its-sign
  (is (equal "-500ms" (time-format -500)))
  ;; Math.round(-1.5) is -1, so this is not -2
  (is (equal "-1s" (time-format -1500)))
  (is (equal "-1d" (time-format (- +time-day+)))))

;;; ---------------------------------------------------------------------------
;;; Templates
;;; ---------------------------------------------------------------------------

(test a-template-without-a-field-is-unchanged
  (is (equal "no fields here" (time-template "no fields here" 0))))

(test the-milliseconds-field-is-padded-to-three-digits
  (is (equal "123" (time-template "SSS" 1789905584123)))
  (is (equal "007" (time-template "SSS" 1789905584007)))
  (is (equal "000" (time-template "SSS" 1789905584000))))

(test the-timestamp-is-decoded-in-the-hosts-zone
  ;; local fields, which is what JavaScript's getFullYear and its siblings read;
  ;; the host's zone is asked for rather than assumed, so this holds anywhere
  (let* ((milliseconds 1789905584123)
         (whole (floor milliseconds 1000)))
    (multiple-value-bind (second minute hour date month year)
        (decode-universal-time (+ 2208988800 whole))
      (is (equal (format nil "~d-~2,'0d-~2,'0d ~2,'0d:~2,'0d:~2,'0d"
                         year month date hour minute second)
                 (time-template "yyyy-MM-dd hh:mm:ss" milliseconds))))))

(test a-field-is-substituted-once-and-over-the-result-of-the-last
  ;; String.replace with a string pattern replaces one occurrence, and each field
  ;; is substituted over the result of the previous one.  So the second `yyyy`
  ;; loses its first two characters to `yy` instead of being rendered as a year,
  ;; which is what one pass over the template would have done.
  (let* ((milliseconds 1789905584123)
         (year (nth-value 5 (decode-universal-time (+ 2208988800 (floor milliseconds 1000)))))
         (digits (princ-to-string year)))
    (is (equal (format nil "~a ~ayy" digits (subseq digits 2))
               (time-template "yyyy yyyy" milliseconds)))))
