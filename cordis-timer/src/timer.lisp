;;;; timer.lisp --- disposable timer helpers
;;;;
;;;; Port of vendor/timer/src/index.ts.  The service mixes six helpers onto the
;;;; context, so a plugin reaches them the way it reaches any other service member;
;;;; every timer is registered as an effect, which is what ties it to the fiber that
;;;; asked for it.
;;;;
;;;; The helpers take the reading context first, which is this port's convention for
;;;; every entry point that acts on one, and it is what the original's traceable
;;;; proxy supplies as `this.ctx`.  The mixed-in keys therefore need no context
;;;; argument: `(funcall (context-get ctx 'timeout) callback delay)` is the port's
;;;; spelling of `ctx.timeout(callback, delay)`.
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
;;;;     One that touches a context, a fiber store, or an effect list must tolerate
;;;;     being interrupted wherever that thread happens to be.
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
;;;;     The original returns a callable function carrying a `dispose` property.  A
;;;;     Common Lisp function carries no properties, so the two travel together in
;;;;     a structure instead.

(in-package #:cordis-timer)

;;; ---------------------------------------------------------------------------
;;; Scheduling
;;; ---------------------------------------------------------------------------

(defun %now ()
  "Seconds since an arbitrary epoch, for the throttle arithmetic."
  (/ (get-internal-real-time) internal-time-units-per-second))

(defun %schedule (function delay &key repeat)
  "Run FUNCTION once after DELAY seconds, or every DELAY seconds when REPEAT is set.

Returns a canceller.  FUNCTION runs on a timer thread; see the file header."
  (let ((timer (sb-ext:make-timer function)))
    (sb-ext:schedule-timer timer delay :repeat-interval (and repeat delay))
    (lambda () (sb-ext:unschedule-timer timer))))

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

`ctx.interval(delay)` with no callback returns an object a `for await` loop drives,
resolving once per tick and finishing when the loop returns or throws.  A Common Lisp
has no async iteration, so this object blocks instead: TICKER-NEXT waits for the next
tick and answers NIL once the ticker stopped.  The error-injection half of the
protocol has no counterpart, because a loop here signals its own errors.

The ticker keeps its own schedule, so a consumer that runs long does not shift
every later tick by its own running time.  Ticks that fall while the consumer is
away are dropped, as the original's `setInterval` drops them; see TICKER-NEXT.

DELAY and NEXT-TICK are exact rationals.  The clock is read as one, and an absolute
reading carried in a single-float loses precision as the process runs, because the
float's spacing grows with the magnitude of the reading: a deadline kept that way
would let a tick fire early — a fraction of a millisecond after an hour of uptime,
several milliseconds after a day.  A tick that fires before its deadline is the one
thing this schedule promises not to do."
  (ctx nil)
  (delay 0)
  (next-tick 0)
  (stopped nil)
  (disposer nil))

;;; ---------------------------------------------------------------------------
;;; The helpers
;;; ---------------------------------------------------------------------------
;;; They come before the service because its members are these very functions: a
;;; mixed-in key has to be a member of the service object, so the six slots hold
;;; the helpers themselves.

(defun %timeout-callback (ctx callback delay)
  "Run CALLBACK once after DELAY seconds.

Returns the effect's disposer, which cancels a timer that has not fired yet.  The
fired callback disposes the effect itself, so a timeout that ran leaves nothing
behind.

The original schedules from inside the effect body and calls the disposer it is
about to return; a timer thread could fire before that assignment here, so the
scheduling happens after the effect is registered and the callback disposes it by
name."
  (let ((disposer nil)
        (cancel nil))
    (setf disposer (cordis:context-effect ctx
                                          (lambda () (lambda () (when cancel (funcall cancel))))
                                          "ctx.timeout()"))
    (setf cancel (%schedule (lambda () (funcall disposer) (funcall callback)) delay))
    disposer))

(defun %interval-callback (ctx callback delay)
  "Run CALLBACK every DELAY seconds.

Returns the effect's disposer, which stops the timer; the timer also stops when the
fiber that asked for it unloads."
  (let ((cancel nil))
    (cordis:context-effect ctx
                           (lambda ()
                             (setf cancel (%schedule callback delay :repeat t))
                             (lambda () (when cancel (funcall cancel))))
                           "ctx.interval()")))

(defun timer-timeout (ctx first &optional second)
  "Run FIRST once after SECOND seconds, or block for FIRST seconds.

The original's `timeout` has two overloads, told apart by the type of its first
argument: a callback runs once and returns a disposer, and a number is a delay the
promise form waits out.  This port keeps both under one name: a function runs once,
a number blocks for that long; see TIMER-WAIT."
  (if (functionp first)
      (%timeout-callback ctx first second)
      (timer-wait ctx first)))

(defun timer-interval (ctx first &optional second)
  "Run FIRST every SECOND seconds, or return a ticker ticking every FIRST seconds.

The original's `interval` has two overloads: a callback runs repeatedly and returns a
disposer, a number returns an async iterator.  A function repeats here, and a number
returns a TICKER; see TIMER-TICKS."
  (if (functionp first)
      (%interval-callback ctx first second)
      (timer-ticks ctx first)))

(defun timer-wait (ctx delay)
  "Block for DELAY seconds, returning NIL once the time passed.

The original's `timeout(delay)` hands back a promise a caller awaits, and the
synchronous counterpart of awaiting is to block.  The wait is registered as an
effect like the other helpers, which is what lets a disposer end it early: the wait
then signals, the way the original's promise rejects.  The deadline is an exact
rational for the reason the ticker's is, and the cost of getting that wrong is the
same one: a wait that ends before its delay."
  (let ((cancelled nil)
        (fiber (cordis:context-fiber ctx))
        (disposer nil))
    (setf disposer (cordis:context-effect ctx
                                          (lambda () (lambda () (setf cancelled t)))
                                          "ctx.timeout()"))
    (prog1 nil
      ;; The effect is unregistered either way, because the wait is over; only a
      ;; disposer that got there first makes the wait signal, which is what a
      ;; promise that already resolved ignores when its cleanup rejects it.
      ;;
      ;; The fiber's uid is what a wait inside that fiber's own body watches: an
      ;; effect's cleanup runs when the fiber unloads, and a fiber whose body is
      ;; still running does not unload until it returns, so the cleanup alone could
      ;; not end this wait.  Disposing clears the uid at once.
      (let ((interrupted (%wait-until (+ (%now) (rational delay))
                                      (lambda ()
                                        (or cancelled
                                            (null (cordis:fiber-uid fiber)))))))
        (funcall disposer)
        (when interrupted
          (error 'context-disposed-error))))))

(defun timer-ticks (ctx delay)
  "Return a TICKER that ticks every DELAY seconds.

The counterpart of the original's `interval(delay)`, which returns an async iterator
a `for await` loop drives.  The ticker belongs to CTX's fiber, so unloading it stops
the ticker and ends a TICKER-NEXT that is waiting."
  (let* ((delay (rational delay))        ; an exact rational, see the struct's docstring
         (ticker (%make-ticker :ctx ctx :delay delay :next-tick (+ (%now) delay))))
    (setf (ticker-disposer ticker)
          (cordis:context-effect ctx
                                 (lambda () (lambda () (setf (ticker-stopped ticker) t)))
                                 "ctx.interval()"))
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
      (when (ticker-stopped ticker) (return nil))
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

This is the counterpart of the original iterator's `return`, which finishes the loop
and disposes the effect that kept the interval running."
  (setf (ticker-stopped ticker) t)
  (funcall (ticker-disposer ticker))
  nil)

(defun timer-set-timeout (ctx callback delay)
  "Run CALLBACK once after DELAY seconds.

The original marks this deprecated in favour of TIMER-TIMEOUT and keeps it, so this
port keeps it too."
  (timer-timeout ctx callback delay))

(defun timer-set-interval (ctx callback delay)
  "Run CALLBACK every DELAY seconds.

The original marks this deprecated in favour of TIMER-INTERVAL and keeps it, so
this port keeps it too."
  (timer-interval ctx callback delay))

;;; ---------------------------------------------------------------------------
;;; Throttle and debounce
;;; ---------------------------------------------------------------------------

(defun %schedule-callable (ctx label trigger no-trailing)
  "Build the SCHEDULED that a throttling or debouncing helper returns.

The effect is registered for its cleanup alone, which is what the original's
`_schedule` does: a timer is created per call, and disposal both cancels a pending
one and tells TRIGGER not to schedule another.  NO-TRAILING initializes the flag
that TRIGGER reads, which is the original's own trick: a throttle that may not run
a trailing call starts out as if it had been disposed."
  (let ((disposed no-trailing)
        (cancel nil))
    (let ((disposer (cordis:context-effect
                     ctx
                     (lambda ()
                       (lambda ()
                         (setf disposed t)
                         (when cancel (funcall cancel))))
                     label)))
      (make-scheduled (lambda (&rest arguments)
                        (when cancel (funcall cancel))
                        (setf cancel (funcall trigger arguments disposed)))
                      disposer))))

(defun timer-throttle (ctx callback delay &optional no-trailing)
  "Return a SCHEDULED running CALLBACK at most once per DELAY seconds.

The first call runs at once and a later call within DELAY waits out the remainder
before running; NO-TRAILING drops that trailing call.  The helper is cancelled when
the fiber that asked for it unloads."
  (let ((last-call nil))
    (%schedule-callable
     ctx "ctx.throttle()"
     (lambda (arguments disposed)
       (let* ((now (%now))
              ;; nothing has run yet, so as far as this helper cares the delay has
              ;; already elapsed
              (remaining (if last-call (- delay (- now last-call)) 0)))
         (if (<= remaining 0)
             (progn
               (setf last-call (%now))
               (apply callback arguments)
               nil)
             (unless disposed
               (%schedule (lambda ()
                            (setf last-call (%now))
                            (apply callback arguments))
                          remaining)))))
     no-trailing)))

(defun timer-debounce (ctx callback delay)
  "Return a SCHEDULED running CALLBACK once DELAY seconds pass without another call.

Every call restarts the wait, so only the last call in a burst runs.  The helper is
cancelled when the fiber that asked for it unloads."
  (%schedule-callable
   ctx "ctx.debounce()"
   (lambda (arguments disposed)
     (unless disposed
       (%schedule (lambda () (apply callback arguments)) delay)))
   nil))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice timer (cordis:service)
    ((timeout :initform #'timer-timeout)
     (interval :initform #'timer-interval)
     (throttle :initform #'timer-throttle)
     (debounce :initform #'timer-debounce)
     (set-timeout :initform #'timer-set-timeout)
     (set-interval :initform #'timer-set-interval))
  :documentation
  "Disposable timer helpers, registered as `timer`.

Each helper registers its timer as an effect on the context it was called from, so
the timer dies with that fiber; a one-shot helper also disposes its own effect when
it fires.  The six members are mixed onto the root context under the original's
names, which is where the original's `ctx.mixin` puts them.")

(defun timer-p (value)
  "Return T when VALUE is a timer service."
  (typep value 'timer))

(defun make-timer (ctx)
  "Create a timer service on CTX."
  (make-instance 'timer :ctx ctx))

(defmethod initialize-instance :after ((timer timer) &key)
  "Mix the six members onto the root context.

The mixin lands on the root context because that is where the original's
`ctx.mixin` puts it: it defines the accessors on the reflect service's own context,
which every other context inherits."
  (cordis:context-mixin
   (cordis:context-root (cordis:service-ctx timer)) 'timer
   '(timeout interval throttle debounce set-timeout set-interval)))
