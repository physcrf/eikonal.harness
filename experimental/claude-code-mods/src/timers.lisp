;;;; timers.lisp --- the timers the engine owns on one mod's behalf
;;;;
;;;; Port of `TimerSet' in `packages/experimental/claude-code-mods/src/
;;;; engine.ts': `$.clock.after' and `$.clock.every' schedule callbacks that
;;;; belong to a mod, and closing the set cancels every scheduled timer, refuses
;;;; new ones, and waits for the callbacks already running — so a mod cannot
;;;; reschedule itself or touch the host after unload.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The clock is virtual and advanced by the host
;;;;     `setTimeout'/`setInterval' have no synchronous counterpart that a test
;;;;     can drive.  A timer set keeps a virtual NOW; TIMER-SET-ADVANCE moves it
;;;;     and fires everything due, which is what a host does when it learns time
;;;;     passed.  The observable contract is the same: due timers fire once,
;;;;     intervals reschedule, cancel is idempotent, close refuses new work and
;;;;     reports a callback failure instead of throwing it at the host.
;;;;   A running callback is synchronous
;;;;     `Promise.resolve().then(fn)' lets the original await callbacks in flight
;;;;     when it closes.  A callback here runs inside the advancing call, so by the
;;;;     time CLOSE returns nothing is running; the reported failure is the one
;;;;     part of the original's bookkeeping this port still needs.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defstruct (mod-timer (:constructor %make-mod-timer (&key handler due interval)))
  "One scheduled callback, and the handle its owner can cancel."
  (handler nil :read-only t)
  (due 0)
  (interval nil :read-only t)
  (cancelled nil))

(defstruct (timer-set (:constructor make-timer-set (&key report owner)))
  "The timers one mod owns in one session."
  (report nil :read-only t)
  (owner "" :read-only t)
  (active '())
  (closed nil)
  (now 0))

(defun %timer-report-failure (set condition)
  (let ((report (timer-set-report set)))
    (when report
      (funcall report (format nil "~a: timer callback failed: ~a"
                              (timer-set-owner set) condition)))))

(defun timer-set-after (set milliseconds handler)
  "Schedule HANDLER once, MILLISECONDS from the set's current time.

Answers the handle; a closed set answers an inert one, which is what the
original's `{ cancel() {} }` does."
  (if (timer-set-closed set)
      (%make-mod-timer :handler handler :due (timer-set-now set))
      (let ((timer (%make-mod-timer :handler handler
                                    :due (+ (timer-set-now set) milliseconds))))
        (push timer (timer-set-active set))
        timer)))

(defun timer-set-every (set milliseconds handler)
  "Schedule HANDLER every MILLISECONDS until cancelled or the set closes."
  (if (timer-set-closed set)
      (%make-mod-timer :handler handler :due (timer-set-now set))
      (let ((timer (%make-mod-timer :handler handler
                                    :interval milliseconds
                                    :due (+ (timer-set-now set) milliseconds))))
        (push timer (timer-set-active set))
        timer)))

(defun mod-timer-cancel (timer)
  "Cancel TIMER.  Cancelling twice is a no-op."
  (setf (mod-timer-cancelled timer) t)
  nil)

(defun %timer-due-p (timer set)
  (<= (mod-timer-due timer) (timer-set-now set)))

(defun %fire-timer (set timer)
  (handler-case (progn (funcall (mod-timer-handler timer)) nil)
    (error (condition) (%timer-report-failure set condition))))

(defun timer-set-advance (set milliseconds)
  "Move the set's clock forward MILLISECONDS and fire every timer that became due.

One-shot timers fire once and leave; an interval fires once per elapsed period,
so advancing across several periods runs it once per period.  A closed set does
nothing."
  (unless (timer-set-closed set)
    (incf (timer-set-now set) milliseconds)
    (loop
      ;; Fire the earliest due timer first, so one callback scheduling another
      ;; cannot jump ahead of a timer that was already due.
      (let ((due (loop for timer in (timer-set-active set)
                       when (and (not (mod-timer-cancelled timer))
                                 (%timer-due-p timer set))
                         collect timer into candidates
                       finally (return (sort candidates #'<
                                             :key #'mod-timer-due)))))
        (unless due (return))
        (let ((timer (first due)))
          (cond
            ((mod-timer-interval timer)
             (incf (mod-timer-due timer) (mod-timer-interval timer))
             (%fire-timer set timer))
            (t
             (setf (timer-set-active set)
                   (delete timer (timer-set-active set) :test #'eq))
             (%fire-timer set timer)))))))
  nil)

(defun timer-set-close (set)
  "Cancel every scheduled timer and refuse new ones."
  (setf (timer-set-closed set) t
        (timer-set-active set) '())
  nil)
