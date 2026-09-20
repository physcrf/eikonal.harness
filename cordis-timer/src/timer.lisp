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
;;;;     callback runs on a timer thread, and that crosses the port's documented
;;;;     single-threaded contract: a callback that touches a context, a fiber store,
;;;;     or an effect list does so from another thread, so serializing it is the
;;;;     host's business.  A callback that signals also cannot propagate the
;;;;     condition to the caller, because there is no caller left by the time it
;;;;     runs.
;;;;
;;;;   The promise forms are gone
;;;;     `timeout(delay)` returns a promise and `interval(delay)` an async iterator.
;;;;     This port is synchronous, so both forms are absent and the callback is
;;;;     required.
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

(defstruct (scheduled (:constructor make-scheduled (call dispose)))
  "A timer helper's function together with the effect that cancels it.

CALL is what a caller invokes; DISPOSE unregisters the effect, which also cancels
whatever timer that helper has pending."
  (call nil)
  (dispose nil))

;;; ---------------------------------------------------------------------------
;;; The helpers
;;; ---------------------------------------------------------------------------
;;; They come before the service because its members are these very functions: a
;;; mixed-in key has to be a member of the service object, so the six slots hold
;;; the helpers themselves.

(defun timer-timeout (ctx callback delay)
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

(defun timer-interval (ctx callback delay)
  "Run CALLBACK every DELAY seconds.

Returns the effect's disposer, which stops the timer; the timer also stops when the
fiber that asked for it unloads."
  (let ((cancel nil))
    (cordis:context-effect ctx
                           (lambda ()
                             (setf cancel (%schedule callback delay :repeat t))
                             (lambda () (when cancel (funcall cancel))))
                           "ctx.interval()")))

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
