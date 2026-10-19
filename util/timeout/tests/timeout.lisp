;;;; timeout.lisp --- the reason, the arithmetic, the deadline, and the watchdog

(in-package #:eikonal.harness.util.timeout/tests)

(in-suite timeout-suite)

;;; ---------------------------------------------------------------------------
;;; The reason
;;; ---------------------------------------------------------------------------

(test a-timeout-reason-carries-its-code-and-seconds
  (let ((reason (make-condition 'timeout-reason :code "BASH_TIMEOUT" :seconds 0.1)))
    (is (typep reason 'error))
    (is (equal "BASH_TIMEOUT" (timeout-reason-code reason)))
    (is (= 0.1 (timeout-reason-seconds reason)))
    (is (equal "BASH_TIMEOUT after 0.1s" (princ-to-string reason)))))

(test timeout-of-classifies-only-the-code-it-is-given
  (let* ((reason (make-condition 'timeout-reason :code "BASH_TIMEOUT" :seconds 0.1))
         (signal (aborted-with reason)))
    (is (eq reason (timeout-of signal "BASH_TIMEOUT")))
    (is (eq reason (timeout-of signal)))                  ; unscoped accepts any
    (is (null (timeout-of signal "WEB_FETCH_TIMEOUT")))))

(test timeout-of-ignores-a-reason-that-is-not-a-timeout
  (is (null (timeout-of (aborted-with (make-condition 'simple-error
                                                      :format-control "other")))))
  (is (null (timeout-of (aborted-with 'user-cancelled))))
  (is (null (timeout-of (make-abort-signal)))))

(test timeout-of-reads-a-signalled-condition
  ;; the port's substitute for the original's bare `{ reason }` carrier: a
  ;; capability here reports an abort by signalling the condition it was handed
  (let ((reason (make-condition 'timeout-reason :code "WEB_FETCH_TIMEOUT" :seconds 0.05)))
    (is (eq reason (timeout-of reason)))
    (is (eq reason (timeout-of reason "WEB_FETCH_TIMEOUT")))
    (is (null (timeout-of reason "BASH_TIMEOUT")))))

(test timeout-of-accepts-a-symbol-code
  (let ((signal (aborted-with (make-condition 'timeout-reason
                                              :code :tool-timeout :seconds 1))))
    (is (eq :tool-timeout (timeout-reason-code (timeout-of signal :tool-timeout))))
    (is (null (timeout-of signal :other)))))

(test an-outer-deadlines-timeout-is-not-mistaken-for-the-inner-code
  ;; the upstream handed to the inner deadline is itself a deadline that already
  ;; timed out, so scoping the inner lookup to its own code must read that as an
  ;; ordinary upstream cancellation rather than as this capability's expiry
  (let ((outer (make-abort-signal)))
    (abort-signal-abort outer (make-condition 'timeout-reason
                                              :code "OUTER_TIMEOUT" :seconds 0.03))
    (let ((inner (make-deadline outer 60 "BASH_TIMEOUT")))
      (is (abort-signal-aborted-p (deadline-signal inner)))
      (is (null (timeout-of (deadline-signal inner) "BASH_TIMEOUT")))
      (is (equal "OUTER_TIMEOUT" (timeout-reason-code (timeout-of (deadline-signal inner)))))
      (deadline-dispose inner))))

;;; ---------------------------------------------------------------------------
;;; Clamping a hint
;;; ---------------------------------------------------------------------------

(test clamp-timeout-fills-the-default-when-the-hint-is-absent
  (is (= 120 (clamp-timeout nil 120 600))))

(test clamp-timeout-caps-the-hint-at-the-maximum
  (is (= 600 (clamp-timeout 999 120 600))))

(test clamp-timeout-keeps-a-valid-hint
  (is (= 5 (clamp-timeout 5 120 600))))

(test clamp-timeout-caps-the-default-itself
  ;; a misconfigured backend never exceeds its own cap
  (is (= 600 (clamp-timeout nil 900 600))))

(test clamp-timeout-rejects-a-non-finite-hint-with-the-callers-name
  (is (search "bash-local: request.timeout must be a positive finite number"
              (error-message-of (lambda () (clamp-timeout (a-nan) 100 200
                                                          "bash-local: request.timeout")))))
  (is (search "timeout must be a positive finite number"
              (error-message-of (lambda () (clamp-timeout (an-infinity) 100 200))))))

(test clamp-timeout-rejects-a-non-positive-hint
  ;; zero is not a way to say "no hint": NIL is, and zero is refused like any other
  ;; non-positive value
  (is (search "must be a positive finite number"
              (error-message-of (lambda () (clamp-timeout 0 100 200)))))
  (is (search "must be a positive finite number"
              (error-message-of (lambda () (clamp-timeout -1 100 200))))))

;;; ---------------------------------------------------------------------------
;;; Deadlines
;;; ---------------------------------------------------------------------------

(test a-deadline-aborts-with-its-reason-after-the-elapsed-time
  (let* ((deadline (make-deadline nil 0.03 "BASH_TIMEOUT"))
         (signal (deadline-signal deadline)))
    (is (not (abort-signal-aborted-p signal)))
    (is (wait-until-aborted signal))
    (let ((reason (timeout-of signal)))
      (is (typep reason 'timeout-reason))
      (is (equal "BASH_TIMEOUT" (timeout-reason-code reason)))
      (is (= 0.03 (timeout-reason-seconds reason))))
    (deadline-dispose deadline)))

(test disposing-a-deadline-clears-its-timer
  (let* ((deadline (make-deadline nil 0.05 "BASH_TIMEOUT"))
         (signal (deadline-signal deadline)))
    (deadline-dispose deadline)
    (deadline-dispose deadline)                 ; a second call is harmless
    (sleep 0.2)
    (is (not (abort-signal-aborted-p signal)))
    (is (null (timeout-of signal)))))

(test a-deadline-refuses-a-non-finite-timeout
  (is (search "positive finite"
              (error-message-of (lambda () (make-deadline nil (an-infinity) "BASH_TIMEOUT")))))
  ;; the NaN is refused by the check before the sentinel test, not by the arithmetic
  (is (search "positive finite"
              (error-message-of (lambda () (make-deadline nil (a-nan) "BASH_TIMEOUT"))))))

(test a-deadline-forwards-an-upstream-cancel-as-not-a-timeout
  (let* ((upstream (make-abort-signal))
         (deadline (make-deadline upstream 60 "BASH_TIMEOUT"))
         (signal (deadline-signal deadline)))
    (abort-signal-abort upstream 'user-cancelled)
    (is (abort-signal-aborted-p signal))
    (is (null (timeout-of signal)))
    (deadline-dispose deadline)))

(test a-cancel-that-fires-first-is-not-a-timeout
  (let* ((upstream (make-abort-signal))
         (deadline (make-deadline upstream 0.05 "BASH_TIMEOUT"))
         (signal (deadline-signal deadline)))
    (abort-signal-abort upstream 'user-cancelled)     ; before the timer
    (sleep 0.2)                                       ; and the timer fires too
    (is (abort-signal-aborted-p signal))
    ;; the first cause stands, so the timer that elapsed afterwards changes nothing
    (is (null (timeout-of signal)))
    (deadline-dispose deadline)))

(test a-timeout-that-fires-first-keeps-its-classification
  (let* ((upstream (make-abort-signal))
         (deadline (make-deadline upstream 0.03 "WEB_FETCH_TIMEOUT"))
         (signal (deadline-signal deadline)))
    (is (wait-until-aborted signal))
    (is (equal "WEB_FETCH_TIMEOUT" (timeout-reason-code (timeout-of signal))))
    (abort-signal-abort upstream 'too-late)
    (is (equal "WEB_FETCH_TIMEOUT" (timeout-reason-code (timeout-of signal))))
    (deadline-dispose deadline)))

(test a-deadline-forwards-an-upstream-that-was-already-gone
  (let ((upstream (make-abort-signal)))
    (abort-signal-abort upstream 'already-gone)
    (let ((deadline (make-deadline upstream 60 "BASH_TIMEOUT")))
      (is (abort-signal-aborted-p (deadline-signal deadline)))
      (is (null (timeout-of (deadline-signal deadline))))
      (deadline-dispose deadline))))

(test a-non-positive-timeout-arms-no-timer
  (let* ((upstream (make-abort-signal))
         (deadline (make-deadline upstream 0 "BASH_TIMEOUT"))
         (signal (deadline-signal deadline)))
    ;; with an upstream the deadline is that very signal, so one call shape stays
    ;; transparent for untimed work
    (is (eq upstream signal))
    (sleep 0.2)
    (is (not (abort-signal-aborted-p signal)))
    (abort-signal-abort upstream 'kill)
    (is (abort-signal-aborted-p signal))
    (is (null (timeout-of signal)))              ; never a timeout
    (deadline-dispose deadline)))

(test a-negative-timeout-is-the-same-as-zero
  (let ((deadline (make-deadline nil -5 "BASH_TIMEOUT")))
    (sleep 0.1)
    (is (not (abort-signal-aborted-p (deadline-signal deadline))))
    (deadline-dispose deadline)))

(test a-non-positive-timeout-without-an-upstream-never-aborts
  (let ((deadline (make-deadline nil 0 "BASH_TIMEOUT")))
    (sleep 0.1)
    (is (not (abort-signal-aborted-p (deadline-signal deadline))))
    (is (null (timeout-of (deadline-signal deadline))))
    (deadline-dispose deadline)))

;;; ---------------------------------------------------------------------------
;;; Idle watchdogs
;;; ---------------------------------------------------------------------------

(test a-watchdog-arms-only-while-a-demand-is-outstanding
  (let* ((watchdog (make-idle-watchdog nil 0.05 "LLM_STREAM_IDLE_TIMEOUT"))
         (signal (idle-watchdog-signal watchdog)))
    ;; nothing outstanding, so no timer is armed and none can fire
    (sleep 0.15)
    (is (not (abort-signal-aborted-p signal)))
    ;; a demand that returns well inside the interval leaves the timer disarmed, so
    ;; the time a consumer spends between reads is not provider idle time
    (is (eq :first (idle-watchdog-next watchdog (lambda () (sleep 0.005) :first))))
    (is (not (abort-signal-aborted-p signal)))
    (sleep 0.15)
    (is (not (abort-signal-aborted-p signal)))
    (is (eq signal (idle-watchdog-signal watchdog)))     ; one stable signal
    ;; a demand that outlives the interval fires it
    (is (eq :second (idle-watchdog-next watchdog (lambda () (sleep 0.15) :second))))
    (is (equal "LLM_STREAM_IDLE_TIMEOUT"
               (timeout-reason-code (timeout-of signal "LLM_STREAM_IDLE_TIMEOUT"))))))

(test a-watchdog-pulse-rearms-an-outstanding-demand
  (let* ((watchdog (make-idle-watchdog nil 0.1 "LLM_STREAM_IDLE_TIMEOUT"))
         (signal (idle-watchdog-signal watchdog)))
    ;; a pulse with nothing outstanding is a no-op, so it cannot arm a timer that
    ;; would then count the consumer's own think time
    (idle-watchdog-pulse watchdog)
    (sleep 0.2)
    (is (not (abort-signal-aborted-p signal)))
    ;; inside a demand, a pulse restarts the interval
    (is (not (idle-watchdog-next watchdog
                                 (lambda ()
                                   (sleep 0.07)
                                   (idle-watchdog-pulse watchdog)
                                   (sleep 0.07)
                                   (abort-signal-aborted-p signal)))))
    ;; and a demand that stops rearming lets the interval pass
    (idle-watchdog-next watchdog (lambda () (sleep 0.15) :third))
    (is (abort-signal-aborted-p signal))))

(test a-watchdog-keeps-an-upstream-cancel-distinct
  (let* ((upstream (make-abort-signal))
         (watchdog (make-idle-watchdog upstream 0.1 "LLM_STREAM_IDLE_TIMEOUT"))
         (signal (idle-watchdog-signal watchdog)))
    (abort-signal-abort upstream 'caller-cancelled)
    (is (abort-signal-aborted-p signal))
    (is (null (timeout-of signal "LLM_STREAM_IDLE_TIMEOUT")))
    (sleep 0.2)
    ;; the timer that fires afterwards cannot claim a reason the cancel already took
    (is (eq 'caller-cancelled (abort-signal-reason signal)))))

(test disposing-a-watchdog-clears-an-outstanding-arm
  (let* ((watchdog (make-idle-watchdog nil 0.05 "LLM_STREAM_IDLE_TIMEOUT"))
         (signal (idle-watchdog-signal watchdog)))
    (is (eq :read (idle-watchdog-next watchdog
                                      (lambda ()
                                        (idle-watchdog-dispose watchdog)
                                        (sleep 0.15)
                                        :read))))
    (is (not (abort-signal-aborted-p signal)))
    (sleep 0.1)
    (is (not (abort-signal-aborted-p signal)))
    (is (search "disposed"
                (error-message-of (lambda () (idle-watchdog-next watchdog (lambda () :x))))))
    (idle-watchdog-dispose watchdog)))          ; a second call is harmless

(test a-watchdog-refuses-invalid-bounds-and-a-second-demand
  (is (search "positive finite"
              (error-message-of (lambda () (make-idle-watchdog nil 0 "IDLE")))))
  (is (search "positive finite"
              (error-message-of (lambda () (make-idle-watchdog nil (a-nan) "IDLE")))))
  (is (search "positive finite"
              (error-message-of (lambda () (make-idle-watchdog nil (an-infinity) "IDLE")))))
  (let ((watchdog (make-idle-watchdog nil 0.5 "IDLE")))
    (is (search "already has a demand outstanding"
                (error-message-of
                 (lambda ()
                   (idle-watchdog-next watchdog
                                       (lambda () (idle-watchdog-next watchdog
                                                                      (lambda () :inner))))))))
    (idle-watchdog-dispose watchdog)))
