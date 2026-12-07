;;;;
;;;; timeout.lisp --- deadline fusion, idle watching, and classification
;;;;
;;;; Port of packages/util/timeout/src/index.ts.  The original shares the timing
;;;; and the classification and leaves the hard kill to each capability; this port
;;;; keeps that boundary, which is why nothing here stops anybody's work.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   Time is measured in seconds
;;;;     `MAX_TIMER_DELAY_MS`, `timeoutMs`, and the rest count milliseconds, and
;;;;     SBCL's timers count seconds.  This port keeps one unit throughout rather
;;;;     than converting at the boundary, as the upstream timer does.
;;;;
;;;;   There is no maximum delay
;;;;     `MAX_TIMER_DELAY_MS` is 2^31-1 because Node's `setTimeout` silently clamps
;;;;     anything larger to one millisecond; the constant exists so a caller can
;;;;     cap itself first and notice.  SBCL neither clamps nor has a bound a caller
;;;;     could reach: 1e16 seconds schedules fine and 1e20 is where the internal
;;;;     conversion overflows.  Copying a number whose meaning does not transfer
;;;;     would be worse than dropping it, so a delay is required to be positive and
;;;;     finite and nothing more.
;;;;
;;;;   The signal is not a platform global
;;;;     `AbortSignal` is a Web API, so the original never defines one.  Here it is
;;;;     ABORT-SIGNAL, defined in signal.lisp, which is also where the fuse lives.
;;;;
;;;;   A timer callback interrupts the thread that armed it
;;;;     The original hands its callback to the host's loop.  SB-EXT:SCHEDULE-TIMER
;;;;     runs it in the thread that called it, delivered as an interrupt, and no
;;;;     timer thread is created.  Measured on SBCL 2.6.0: the callback's
;;;;     SB-THREAD:*CURRENT-THREAD* is the arming thread even while that thread is
;;;;     in a busy loop, and scheduling from a worker runs the callback in the
;;;;     worker.  Two consequences.  A callback must not signal, because a condition
;;;;     raised there unwinds whatever the interrupted thread was doing; the
;;;;     callbacks below only latch a signal.  And the flags they set are written by
;;;;     the same thread that reads them, so this is preemption rather than a data
;;;;     race, which means a listener must tolerate being called at any point.
;;;;
;;;;   An outstanding demand is a thunk
;;;;     `idleWatchdog.next(iterator)` awaits one iterator demand.  A synchronous
;;;;     read is already blocking, so IDLE-WATCHDOG-NEXT runs the read as a thunk
;;;;     with the timer armed around it.  The error-injection half of the original's
;;;;     iterator protocol has no counterpart, for the reason the upstream timer records:
;;;;     a loop here signals its own errors.

(in-package #:eikonal.harness.util.timeout)

(defparameter +default-tool-timeout-ms+ 600000
  "The default budget for one tool call that does not declare `timeout-ms' (10 minutes).

Shared by the timeout policy (which enforces it) and the tool dispatch pool
(which waits for the group), so the two no longer disagree at 180 s vs 600 s.")

(defparameter +dispatch-timeout-margin-ms+ 20000
  "How much longer the dispatch group waits than one tool's budget (20 seconds).

The group must outlive the tool's own deadline so the structured tool timeout,
not the group's dispatch timeout, is the failure the caller sees.")


(defun %positive-finite-number-p (value)
  "Return T when VALUE is a real greater than zero, with no infinity and no NaN.

The two float tests come before the sign test because SBCL traps these comparisons
rather than answering them: (PLUSP nan) signals FLOATING-POINT-INVALID-OPERATION,
and so does (<= nan 0), which is why MAKE-DEADLINE refuses a NaN before it reaches
its own sentinel test."
  (and (realp value)
       (if (floatp value)
           (and (not (sb-ext:float-nan-p value))
                (not (sb-ext:float-infinity-p value))
                (plusp value))
           (plusp value))))

;;; ---------------------------------------------------------------------------
;;; Classifying an abort
;;; ---------------------------------------------------------------------------

(define-condition timeout-reason (error)
  ((code :initarg :code :reader timeout-reason-code)
   (seconds :initarg :seconds :initform nil :reader timeout-reason-seconds))
  (:report (lambda (condition stream)
             (format stream "~a after ~as"
                     (timeout-reason-code condition)
                     (timeout-reason-seconds condition))))
  (:documentation
   "A capability's own timeout, carrying the code it owns and the deadline elapsed.

The original subclasses `Error` and is carried as a signal's reason rather than
thrown; a condition is the same thing here, and a capability that wants to report
the abort signals the very object it was handed, so TIMEOUT-OF reads it back."))

(defun %reason-of (carrier)
  "Return the abort reason CARRIER holds, or NIL.

An ABORT-SIGNAL carries one.  A TIMEOUT-REASON is one, which is this port's
substitute for the original's bare `{ reason }` carrier: a Common Lisp capability
reports an abort by signalling the condition rather than by rejecting with a
wrapper that holds it."
  (typecase carrier
    (abort-signal (abort-signal-reason carrier))
    (timeout-reason carrier)
    (t nil)))

(defun timeout-of (carrier &optional code)
  "Return CARRIER's timeout reason, or NIL when it holds none, or not this CODE.

CODE is what keeps classification honest under nesting.  A deadline hands its
upstream through unchanged when the upstream is itself a deadline, and the outer
timer's expiry arrives as the inner deadline's upstream cancellation; scoping to
the inner code reads that as an ordinary cancel instead of letting the inner
capability claim a timeout it did not own.  Omitting CODE accepts any timeout.
CODE is compared with EQUAL, so a capability may name itself with a string, a
symbol, or a keyword."
  (let ((reason (%reason-of carrier)))
    (when (typep reason 'timeout-reason)
      (when (or (null code) (equal code (timeout-reason-code reason)))
        reason))))

(defun clamp-timeout (requested default max &optional (name "timeout"))
  "Validate REQUESTED, fall back to DEFAULT, then cap the result at MAX.

NIL means the caller supplied no hint.  Zero does not mean that here, and is
refused along with every other non-positive value, because the non-positive range
belongs to MAKE-DEADLINE's backend-owned sentinel and never to a model- or
plugin-facing knob.  NAME is the caller's own field name, so the message says which
input was bad."
  (when (and requested (not (%positive-finite-number-p requested)))
    (error 'invalid-timeout-error :name name))
  (min (or requested default) max))

;;; ---------------------------------------------------------------------------
;;; Deadlines
;;; ---------------------------------------------------------------------------

(defstruct (deadline (:constructor %make-deadline (signal timer)))
  "A deadline's fused signal together with the timer that ends it.

TIMER is NIL when the deadline armed none, which is the no-timeout sentinel."
  (signal nil)
  (timer nil))

(defun make-deadline (upstream timeout code)
  "Fuse UPSTREAM's cancellation with a TIMEOUT-second deadline stamped CODE.

A non-positive TIMEOUT arms no timer and forwards UPSTREAM alone, or a signal that
never aborts when there is none, so every caller keeps one call shape; that range
is the backend-owned sentinel for untimed background work, not a way for a caller
to switch a timeout off.  A positive TIMEOUT must be finite, because an infinity
or a NaN would otherwise reach the timer.

The signal only notifies.  A capability must hand it to whatever can stop its own
work, or watch it and stop that work itself; racing a blocking wait against the
timer would return to the caller while the process or the socket runs on.  UPSTREAM
is listed before the timer, so an upstream that had already aborted wins the fuse."
  ;; A NaN is refused here rather than by the sentinel test below, because SBCL
  ;; signals on (<= nan 0) instead of answering it, and a condition from inside the
  ;; arithmetic would say nothing about which argument was wrong.
  (when (and (floatp timeout) (sb-ext:float-nan-p timeout))
    (error 'invalid-timeout-error :name "deadline timeout"))
  (cond
    ((<= timeout 0)
     (%make-deadline (or upstream (make-abort-signal)) nil))
    (t
     (unless (%positive-finite-number-p timeout)
       (error 'invalid-timeout-error :name "deadline timeout"))
     (let* ((timer-signal (make-abort-signal))
            (timer (sb-ext:make-timer
                    (lambda ()
                      (abort-signal-abort
                       timer-signal
                       (make-condition 'timeout-reason
                                       :code code :seconds timeout))))))
       (sb-ext:schedule-timer timer timeout)
       (%make-deadline (if upstream
                           (fuse-abort-signals (list upstream timer-signal))
                           timer-signal)
                       timer)))))

(defun deadline-dispose (deadline)
  "Clear DEADLINE's timer, so a timeout that has not fired never will.

Safe to call more than once, and a no-op for a deadline that armed no timer.  Only
the timer is cleared, as upstream does: the signal keeps listening to its upstream,
so an upstream that aborts after this still aborts the deadline's signal."
  (let ((timer (deadline-timer deadline)))
    (when timer
      (sb-ext:unschedule-timer timer)
      (setf (deadline-timer deadline) nil)))
  nil)

;;; ---------------------------------------------------------------------------
;;; Idle watchdogs
;;; ---------------------------------------------------------------------------

(defstruct (idle-watchdog (:constructor %make-idle-watchdog
                           (signal timer-signal timeout code)))
  "A rearmable idle timer around one outstanding read.

SIGNAL is stable for the watchdog's whole life and aborts when UPSTREAM does or
when the idle interval passes with a read outstanding.  TIMER-SIGNAL is the inner
signal the timer aborts, TIMEOUT and CODE are what it is armed with, TIMER holds
the armed timer, OUTSTANDING says whether a read is in flight, and DISPOSED stops
every later arming."
  (signal nil)
  (timer-signal nil)
  (timeout 0)
  (code nil)
  (timer nil)
  (outstanding nil)
  (disposed nil))

(defun %idle-watchdog-arm (watchdog)
  "Arm WATCHDOG's timer, replacing one that is already armed.

A fresh timer is built per arming rather than moved, because SBCL has no way to
push a timer that has already fired back into the future."
  (let ((armed (idle-watchdog-timer watchdog)))
    (when armed
      (sb-ext:unschedule-timer armed)))
  (let* ((timeout (idle-watchdog-timeout watchdog))
         (code (idle-watchdog-code watchdog))
         (signal (idle-watchdog-timer-signal watchdog))
         (timer (sb-ext:make-timer
                 (lambda ()
                   (abort-signal-abort
                    signal
                    (make-condition 'timeout-reason
                                    :code code :seconds timeout))))))
    (sb-ext:schedule-timer timer timeout)
    (setf (idle-watchdog-timer watchdog) timer))
  nil)

(defun make-idle-watchdog (upstream timeout code)
  "Return a watchdog that fires when a read is outstanding for TIMEOUT seconds.

The timer exists only while IDLE-WATCHDOG-NEXT is running its thunk, so the time a
consumer spends between reads never counts as provider idle time.  TIMEOUT must be
positive and finite, and there is no sentinel here: a watchdog that never fires is
a watchdog nobody asked for."
  (unless (%positive-finite-number-p timeout)
    (error 'invalid-timeout-error :name "idle watchdog timeout"))
  (let ((timer-signal (make-abort-signal)))
    (%make-idle-watchdog (if upstream
                             (fuse-abort-signals (list upstream timer-signal))
                             timer-signal)
                         timer-signal timeout code)))

(defun idle-watchdog-next (watchdog thunk)
  "Run THUNK with WATCHDOG's timer armed, and disarm it when THUNK returns.

The counterpart of the original's `next(iterator)`, which awaits one iterator
demand with the timer running; one synchronous demand is a blocking read, so THUNK
is that read.  THUNK must watch WATCHDOG's signal and give up when it aborts,
because this layer only notifies.

A watchdog that was disposed, or that already has a demand in flight, refuses
rather than arming a second timer over the first."
  (when (idle-watchdog-disposed watchdog)
    (error 'idle-watchdog-disposed-error))
  (when (idle-watchdog-outstanding watchdog)
    (error 'idle-watchdog-busy-error))
  (setf (idle-watchdog-outstanding watchdog) t)
  (%idle-watchdog-arm watchdog)
  (unwind-protect (funcall thunk)
    (let ((armed (idle-watchdog-timer watchdog)))
      (when armed
        (sb-ext:unschedule-timer armed)))
    (setf (idle-watchdog-timer watchdog) nil)
    (setf (idle-watchdog-outstanding watchdog) nil)))

(defun idle-watchdog-pulse (watchdog)
  "Rearm WATCHDOG's timer after transport activity that produced no value.

A no-op unless a demand is outstanding, so a pulse arriving between reads cannot
arm a timer that would then count consumer think time as provider idle time."
  (when (and (not (idle-watchdog-disposed watchdog))
             (idle-watchdog-outstanding watchdog))
    (%idle-watchdog-arm watchdog))
  nil)

(defun idle-watchdog-dispose (watchdog)
  "Clear WATCHDOG's timer and refuse every later demand.

Safe to call more than once."
  (unless (idle-watchdog-disposed watchdog)
    (setf (idle-watchdog-disposed watchdog) t)
    (let ((armed (idle-watchdog-timer watchdog)))
      (when armed
        (sb-ext:unschedule-timer armed)))
    (setf (idle-watchdog-timer watchdog) nil))
  nil)
