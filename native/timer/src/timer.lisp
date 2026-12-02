;;;; timer.lisp --- disposable timer helpers owned by a native service
;;;;
;;;; Port of vendor/timer/src/index.ts.  The source service mixed six helpers
;;;; onto the context, so a plugin reached them the way it reaches any other
;;;; service member; every timer was registered as a Cordis fiber effect, which
;;;; is what tied it to the fiber that asked for it.
;;;;
;;;; This native re-home keeps the helpers and their behavior, but the owner is
;;;; the TIMER-SERVICE instance.  A consumer resolves the instance (in a tree,
;;;; through `eikonal.harness.native.compat:host-service') and passes it as the
;;;; helpers' first argument.  Registration is a list of disposers on the
;;;; service: each helper pushes the disposer for the timer it started, the
;;;; timeout and ticker dispose themselves when they end, and DEACTIVATE aborts
;;;; the service's lifetime and runs the remaining list in reverse.  There is no
;;;; context lookup and no `cordis:service' inheritance.
;;;;
;;;; The helpers keep the source's two overloads.  Its promise and async
;;;; iterator forms have no counterpart in a synchronous port, so `timeout' and
;;;; `interval' take either a callback or a number — the number parks the caller
;;;; instead of awaiting.  Its callable-function-with-a-`dispose'-property is a
;;;; SCHEDULED structure here, because a Common Lisp function carries no
;;;; properties.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   Time is measured in seconds
;;;;     `setTimeout` and `setInterval` count milliseconds.  SBCL's timers count
;;;;     seconds, so this port keeps one unit throughout rather than converting at
;;;;     the boundary, and the throttle arithmetic uses the same unit.
;;;;
;;;;   Timers are SBCL timers
;;;;     The original calls the host's `setTimeout`, which runs the callback on the
;;;;     loop that owns the program.  This port calls SB-EXT:MAKE-TIMER, whose
;;;;     callback runs in the thread that armed the timer, delivered as an interrupt
;;;;     rather than on a thread of its own.  Measured on SBCL 2.6.0: no timer
;;;;     thread is created, and the callback's SB-THREAD:*CURRENT-THREAD* is the
;;;;     arming thread even while that thread is in a busy loop.  So the port's
;;;;     single-threaded contract is not crossed by a second thread, but it is
;;;;     crossed by preemption, because the callback can land between any two forms.
;;;;     One that touches the service's disposer list must tolerate being
;;;;     interrupted wherever that thread happens to be.
;;;;
;;;;     A callback that signals is the sharper hazard, and it does propagate.  A
;;;;     condition raised in the callback unwinds the interrupted thread from
;;;;     wherever the interrupt landed, which the original never does, because its
;;;;     error goes to the loop instead.  A helper here hands its caller's callback
;;;;     to a thread that may be in the middle of anything, so a callback that
;;;;     signals takes that thread down with it.
;;;;
;;;;     An interrupt does not cut a `sleep` short either, which is why the waiting
;;;;     helpers poll rather than sleep for the whole delay; see %POLL-INTERVAL+.
;;;;
;;;;   Waiting blocks instead of awaiting
;;;;     `timeout(delay)` returns a promise a caller awaits, and `interval(delay)`
;;;;     an async iterator a `for await` loop drives.  A synchronous program waits
;;;;     by blocking, so the first is TIMER-WAIT and the second a TICKER whose
;;;;     TICKER-NEXT blocks until the next tick.  The iterator's error-injection
;;;;     half has no counterpart, because a loop here signals its own errors.
;;;;
;;;;   A throttled or debounced helper is a SCHEDULED
;;;;     The original returns a callable function carrying a `dispose' property.  A
;;;;     Common Lisp function carries no properties, so the two travel together in
;;;;     a structure instead.
;;;;
;;;; The source's `ctx.mixin' has no counterpart: the six helpers are exported
;;;; functions over the service, not members mixed onto a context.  A caller that
;;;; wants the old call shape resolves the instance once and passes it along.

(in-package #:eikonal.harness.native.timer)

;;; ---------------------------------------------------------------------------
;;; The service name
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +timer-service-name+ 'timer
  :test #'eq
  :documentation "The name a consumer resolves the timer service by.

The source provided the service under the symbol `timer'; the native class is
TIMER-SERVICE (whose DEFINE-SERVICE key is the keyword `:timer-service'), so the
adapter's `:provide' alist maps the class key onto this symbol.  One exported
symbol is what lets every consumer and the tree's row name the same key.")

;;; ---------------------------------------------------------------------------
;;; Scheduling
;;; ---------------------------------------------------------------------------

(defun %now ()
  "Seconds since an arbitrary epoch, for the throttle arithmetic."
  (/ (get-internal-real-time) internal-time-units-per-second))

(defun %stopped-p (service)
  "Whether SERVICE's lifetime has ended."
  (abort-signal-aborted-p (timer-service-lifetime service)))

(defun %schedule (service function delay &key repeat)
  "Run FUNCTION once after DELAY seconds, or every DELAY seconds when REPEAT is set.

Answers a canceller.  FUNCTION runs on a timer thread; see the file header.  A
service whose lifetime has ended arms nothing and a callback that fires after the
lifetime ends does nothing, which is the race the source handled by rejecting a
disposed fiber's effect."
  (let ((timer (sb-ext:make-timer
                (lambda ()
                  (unless (%stopped-p service)
                    (funcall function))))))
    (unless (%stopped-p service)
      (sb-ext:schedule-timer timer delay :repeat-interval (and repeat delay))
      (when (%stopped-p service)
        (ignore-errors (sb-ext:unschedule-timer timer))))
    (lambda () (ignore-errors (sb-ext:unschedule-timer timer)))))

(defparameter +poll-interval+ 0.01
  "How long a blocking wait sleeps between checks of the flag that ends it.

A Common Lisp has no interruptible sleep in the standard, so a wait a disposer can
end has to look for the flag itself.  This is also the longest a cancelled wait can
take to notice.")

(defun %wait-until (deadline cancelled)
  "Sleep until DEADLINE, returning T when CANCELLED was set first.

CANCELLED is a function of no arguments, so the waiter reads the flag itself rather
than a copy of it."
  (loop
    (when (funcall cancelled) (return t))
    (let ((remaining (- deadline (%now))))
      (when (<= remaining 0) (return nil))
      (sleep (min remaining +poll-interval+)))))

(defstruct (scheduled (:constructor make-scheduled (call dispose)))
  "A timer helper's function together with the effect that cancels it.

CALL is what a caller invokes; DISPOSE unregisters the effect, which also cancels
whatever timer that helper has pending."
  (call nil)
  (dispose nil))

(defstruct (ticker (:constructor %make-ticker))
  "The blocking counterpart of the original's async iterator over ticks.

`interval(delay)` with no callback returns an object a `for await` loop drives,
resolving once per tick and finishing when the loop returns or throws.  A Common Lisp
has no async iteration, so this object blocks instead: TICKER-NEXT waits for the next
tick and answers NIL once the ticker stopped.  The error-injection half of the
protocol has no counterpart, because a loop here signals its own errors.

The ticker keeps its own schedule, so a consumer that runs long does not shift
every later tick by its own running time.  Ticks that fall while the consumer is
away are dropped, as the original's `setInterval' drops them; see TICKER-NEXT.

SERVICE is the owner whose lifetime stops the ticker.  DELAY and NEXT-TICK are
exact rationals.  The clock is read as one, and an absolute reading carried in a
single-float loses precision as the process runs, because the float's spacing
grows with the magnitude of the reading: a deadline kept that way would let a tick
fire early — a fraction of a millisecond after an hour of uptime, several
milliseconds after a day.  A tick that fires before its deadline is the one thing
this schedule promises not to do."
  (service nil)
  (delay 0)
  (next-tick 0)
  (stopped nil)
  (disposer nil))

;;; ---------------------------------------------------------------------------
;;; The registration list
;;; ---------------------------------------------------------------------------
;;; Every timer a helper starts is recorded here, which is what the source's
;;; `cordis:context-effect' did with the calling fiber.  The list is the service's,
;;; so DEACTIVATE owns the whole lifetime and a consumer needs no context.

(defun %register (service cancel)
  "Record CANCEL as one active timer on SERVICE and answer its disposer.

The disposer is idempotent and removes itself before running CANCEL, so a timeout
that fires, a caller that disposes it, and DEACTIVATE that drains the list cannot
cancel the same timer twice.  A service whose lifetime has already ended disposes
the registration at once: a helper called after disposal leaves nothing behind."
  (let ((disposed nil)
        (disposer nil))
    (setf disposer
          (lambda ()
            (unless disposed
              (setf disposed t)
              (setf (timer-service-disposers service)
                    (delete disposer (timer-service-disposers service) :test #'eq))
              (funcall cancel))))
    (push disposer (timer-service-disposers service))
    (when (%stopped-p service)
      (funcall disposer))
    disposer))

;;; ---------------------------------------------------------------------------
;;; The helpers
;;; ---------------------------------------------------------------------------

(defun %timeout-callback (service callback delay)
  "Run CALLBACK once after DELAY seconds.

Answers the registration's disposer, which cancels a timer that has not fired yet.
The fired callback disposes the registration itself, so a timeout that ran leaves
nothing behind.

The original schedules from inside the effect body and calls the disposer it is
about to return; a timer thread could fire before that assignment here, so the
scheduling happens after the registration is recorded and the callback disposes it
by name."
  (let ((disposer nil)
        (cancel nil))
    (setf disposer (%register service (lambda () (when cancel (funcall cancel)))))
    (setf cancel (%schedule service (lambda () (funcall disposer) (funcall callback)) delay))
    disposer))

(defun %interval-callback (service callback delay)
  "Run CALLBACK every DELAY seconds.

Answers the registration's disposer, which stops the timer; the timer also stops
when the service's lifetime ends."
  (let ((disposer nil)
        (cancel nil))
    (setf disposer (%register service (lambda () (when cancel (funcall cancel)))))
    (setf cancel (%schedule service callback delay :repeat t))
    disposer))

(defun timer-timeout (service first &optional second)
  "Run FIRST once after SECOND seconds, or block for FIRST seconds.

The original's `timeout' has two overloads, told apart by the type of its first
argument: a callback runs once and returns a disposer, and a number is a delay the
promise form waits out.  This port keeps both under one name: a function runs once,
a number blocks for that long; see TIMER-WAIT."
  (if (functionp first)
      (%timeout-callback service first second)
      (timer-wait service first)))

(defun timer-interval (service first &optional second)
  "Run FIRST every SECOND seconds, or return a ticker ticking every FIRST seconds.

The original's `interval' has two overloads: a callback runs repeatedly and returns
a disposer, a number returns an async iterator.  A function repeats here, and a
number returns a TICKER; see TIMER-TICKS."
  (if (functionp first)
      (%interval-callback service first second)
      (timer-ticks service first)))

(defun timer-wait (service delay)
  "Block for DELAY seconds, returning NIL once the time passed.

The original's `timeout(delay)' hands back a promise a caller awaits, and the
synchronous counterpart of awaiting is to block.  The wait is registered like the
other helpers, which is what lets a disposer end it early: the wait then signals,
the way the original's promise rejects.  The deadline is an exact rational for the
reason the ticker's is, and the cost of getting that wrong is the same one: a wait
that ends before its delay."
  (let ((cancelled nil)
        (disposer nil))
    (setf disposer (%register service (lambda () (setf cancelled t))))
    (prog1 nil
      ;; The registration is removed either way, because the wait is over; only a
      ;; disposer that got there first makes the wait signal, which is what a
      ;; promise that already resolved ignores when its cleanup rejects it.
      ;;
      ;; The service's lifetime is what a wait watches: DEACTIVATE aborts it and
      ;; runs the list, so both the flag and the abort end this wait.
      (let ((interrupted (%wait-until (+ (%now) (rational delay))
                                      (lambda ()
                                        (or cancelled (%stopped-p service))))))
        (funcall disposer)
        (when interrupted
          (error 'context-disposed-error))))))

(defun timer-ticks (service delay)
  "Return a TICKER that ticks every DELAY seconds.

The counterpart of the original's `interval(delay)', which returns an async iterator
a `for await' loop drives.  The ticker belongs to SERVICE, so ending its lifetime
stops the ticker and ends a TICKER-NEXT that is waiting."
  (let* ((delay (rational delay))        ; an exact rational, see the struct's docstring
         (ticker (%make-ticker :service service :delay delay :next-tick (+ (%now) delay))))
    (setf (ticker-disposer ticker)
          (%register service (lambda () (setf (ticker-stopped ticker) t))))
    ticker))

(defun %tick-boundary-after (next-tick delay now)
  "The first boundary of the NEXT-TICK, +DELAY, … sequence that is strictly after NOW.

The sequence is absolute, so a caller that was away for several delays answers the
next boundary instead of one per boundary it missed."
  (if (< now next-tick)
      next-tick
      (+ next-tick (* delay (1+ (floor (- now next-tick) delay))))))

(defun ticker-next (ticker)
  "Block until TICKER's next tick, or return NIL once it has stopped.

A tick that falls while the caller is away is dropped, not replayed: the original
resolves only the promise its loop is already awaiting, so a body that runs for
three delays meets the next boundary once instead of running three times at once.
The boundary is absolute either way, so a slow body does not drag the whole
schedule along behind it."
  ;; The deadline is chosen once, from the first reading of the clock: it is the
  ;; scheduled boundary, or, when that one has already passed, the first boundary
  ;; after now, which is what skips the ticks the caller missed.  Choosing it per
  ;; iteration would push it forward every time the wait ended and never answer.
  (let ((deadline nil))
    (loop
      (when (or (ticker-stopped ticker) (%stopped-p (ticker-service ticker)))
        (return nil))
      (let ((now (%now)))
        (unless deadline
          (setf deadline (%tick-boundary-after (ticker-next-tick ticker)
                                               (ticker-delay ticker) now))))
      (let ((remaining (- deadline (%now))))
        (when (<= remaining 0)
          ;; This boundary is due: consume it and answer the tick, so the next call
          ;; measures from the boundary after it.
          (setf (ticker-next-tick ticker) (+ deadline (ticker-delay ticker)))
          (return t))
        (sleep (min remaining +poll-interval+))))))

(defun ticker-stop (ticker)
  "Stop TICKER, ending a TICKER-NEXT that is waiting.

This is the counterpart of the original iterator's `return', which finishes the loop
and disposes the effect that kept the interval running."
  (setf (ticker-stopped ticker) t)
  (funcall (ticker-disposer ticker))
  nil)

(defun timer-set-timeout (service callback delay)
  "Run CALLBACK once after DELAY seconds.

The original marks this deprecated in favour of TIMER-TIMEOUT and keeps it, so this
port keeps it too."
  (timer-timeout service callback delay))

(defun timer-set-interval (service callback delay)
  "Run CALLBACK every DELAY seconds.

The original marks this deprecated in favour of TIMER-INTERVAL and keeps it, so
this port keeps it too."
  (timer-interval service callback delay))

;;; ---------------------------------------------------------------------------
;;; Throttle and debounce
;;; ---------------------------------------------------------------------------

(defun %schedule-callable (service trigger)
  "Build the SCHEDULED that a throttling or debouncing helper returns.

The registration is made for its cleanup alone: a timer is created per call, and
disposal both cancels a pending one and makes every later call do nothing.  That
last part is the point — a wrapper that outlives its service must not schedule, and
a throttle must not run its immediate branch either; the original added the guard
in timer 1.1.7 after a disposed helper could still fire."
  (let ((disposed nil)
        (cancel nil))
    (let ((disposer (%register service
                              (lambda ()
                                (setf disposed t)
                                (when cancel (funcall cancel))))))
      (make-scheduled (lambda (&rest arguments)
                        (unless (or disposed (%stopped-p service))
                          (when cancel (funcall cancel))
                          (setf cancel (funcall trigger arguments))))
                      disposer))))

(defun timer-throttle (service callback delay &optional no-trailing)
  "Return a SCHEDULED running CALLBACK at most once per DELAY seconds.

The first call runs at once and a later call within DELAY waits out the remainder
before running; NO-TRAILING drops that trailing call.  The helper is cancelled when
the service that owns it is deactivated."
  (let ((last-call nil))
    (%schedule-callable
     service
     (lambda (arguments)
       (let* ((now (%now))
              ;; nothing has run yet, so as far as this helper cares the delay has
              ;; already elapsed
              (remaining (if last-call (- delay (- now last-call)) 0)))
         (if (<= remaining 0)
             (progn
               (setf last-call (%now))
               (apply callback arguments)
               nil)
             (unless no-trailing
               (%schedule service
                          (lambda ()
                            (setf last-call (%now))
                            (apply callback arguments))
                          remaining))))))))

(defun timer-debounce (service callback delay)
  "Return a SCHEDULED running CALLBACK once DELAY seconds pass without another call.

Every call restarts the wait, so only the last call in a burst runs.  The helper is
cancelled when the service that owns it is deactivated."
  (%schedule-callable
   service
   (lambda (arguments)
     (%schedule service (lambda () (apply callback arguments)) delay))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service timer-service
    (:documentation
     "Disposable timer helpers owned by one native service.

CONTEXT is the registration owner the composition passed at construction; the
service keeps it for the lifetime it is mounted under.  LIFETIME is the abort
signal DEACTIVATE fires, which ends a blocked TIMER-WAIT and a TICKER-NEXT and
stops callbacks that fire afterwards.  DISPOSERS is the list every helper records
its registration in; ACTIVATE resets it and DEACTIVATE drains it in reverse.

The helpers take this instance as their first argument, so no body resolves a
service through `cordis:context-get'.")
  ((context :initarg :context :reader timer-service-context)
   (lifetime :initform (make-abort-signal) :accessor timer-service-lifetime)
   (disposers :initform '() :accessor timer-service-disposers)))

(defun timer-service-stopped-p (service)
  "Whether SERVICE's lifetime has ended."
  (%stopped-p service))

(defun timer-service-p (value)
  "Return T when VALUE is a timer service."
  (typep value 'timer-service))

(defun timer-p (value)
  "Return T when VALUE is a timer service.

The source's predicate name, kept because it is the one a consumer reads."
  (timer-service-p value))

(defmethod activate ((service timer-service))
  "Give SERVICE a fresh lifetime and an empty registration list.

The service owns its timers directly, so activation registers nothing by itself;
each helper call records one entry in the list.  Resetting here is what makes a
reload start from a clean lifetime, and it is safe after a partial activation."
  (setf (timer-service-lifetime service) (make-abort-signal)
        (timer-service-disposers service) '())
  service)

(defmethod deactivate ((service timer-service))
  "End SERVICE's lifetime, then run every outstanding registration in reverse.

Aborting first ends a blocked TIMER-WAIT and a TICKER-NEXT and makes callbacks
that fire during teardown no-ops.  Registrations are pushed, so the list already
holds the newest first and DEACTIVATE runs it as it stands — the reverse of the
order the helpers recorded.  The list is drained into a local before anything
runs, so a disposer that re-enters DEACTIVATE cannot run an entry twice."
  (abort-signal-abort (timer-service-lifetime service)
                      "timer service deactivated")
  (let ((disposers (shiftf (timer-service-disposers service) '())))
    (dolist (dispose disposers)
      (funcall dispose)))
  (values))
