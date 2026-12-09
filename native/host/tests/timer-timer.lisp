;;;; timer.lisp --- the native timer service and its helpers
;;;;
;;;; Port of the source suite's `tests/timer.lisp'.  Every case still runs a real
;;;; SBCL timer and waits out the delay it scheduled, so the delays are short and
;;;; the waits are several times longer.  The mount fixture is the native host:
;;;; the service instance comes back from HOST-SERVICE, and disposing the adapter
;;;; fiber is what replaces disposing the source plugin's own fiber.

(in-package #:eikonal.harness.native.timer/tests)

(in-suite timer-suite)

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(test the-service-is-provided-with-its-helpers
  ;; The source asserted the plugin fiber was active and that `timer', `timeout',
  ;; `interval', `throttle', and `debounce' were reachable from the context.  The
  ;; native shape keeps the behavioral half: the instance is provided under the
  ;; consumer key, and the four helpers work through it.  The plugin-shape checks
  ;; (context-mixin members) are gone with the mixin.
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (is (timer-p service))
      (is (eq service (host-service ctx +timer-service-name+)))
      (is (functionp (timer-timeout service (lambda () nil) 0.01)))
      (is (functionp (timer-interval service (lambda () nil) 0.01)))
      (is (scheduled-p (timer-throttle service (lambda () nil) 0.01)))
      (is (scheduled-p (timer-debounce service (lambda () nil) 0.01)))
      (unmount fiber))))

(defun seconds ()
  "Seconds on the same clock the timer helpers measure with."
  (/ (get-internal-real-time) internal-time-units-per-second))

(defvar *ticks* 0
  "What the timer callbacks of the current test have counted.

A callback runs on the arming thread as an interrupt, but the count lives in a
special variable anyway: the read in the test then reloads it rather than keeping
a stale copy in a register, which is the same discipline the source suite used.")

(defmacro counting-callback ()
  "A callback that counts one tick."
  `(lambda () (incf *ticks*)))

(test the-deprecated-aliases-run-their-replacements
  ;; The aliases are reached through the service instance, which is what the
  ;; source's context mixin stood for, and the timers they hand out belong to the
  ;; service's lifetime.
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (setf *ticks* 0)
      (timer-set-timeout service (counting-callback) 0.02)
      (timer-set-interval service (counting-callback) 0.02)
      (sleep 0.15)
      (is (>= *ticks* 2))
      (unmount fiber)
      (let ((after (progn (sleep 0.05) *ticks*)))
        (sleep 0.1)
        (is (= after *ticks*))))))

;;; ---------------------------------------------------------------------------
;;; Timeouts and intervals
;;; ---------------------------------------------------------------------------

(defun timeout-registrations (service)
  "SERVICE's outstanding registrations.

The source counted only the registrations labelled `ctx.timeout()'; here the
service's list holds exactly the helpers its callers started, so the whole list
is the count a timeout test reads."
  (eikonal.harness.native.service:service-disposers service))

(test a-timeout-runs-once-and-leaves-no-effect-behind
  ;; The fired callback disposes the registration it was recorded under, so
  ;; nothing is left holding a timer that already ran.
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((fired 0))
        (timer-timeout service (lambda () (incf fired)) 0.02)
        (is (= 1 (length (timeout-registrations service))))
        (sleep 0.15)
        (is (= 1 fired))
        (is (null (timeout-registrations service))))
      (unmount fiber))))

(test a-pending-timeout-dies-with-the-service-that-owns-it
  ;; The registration belongs to the service, which is what makes a consumer's
  ;; timers go away with it when the mounted fiber is disposed.
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((fired 0))
        (timer-timeout service (lambda () (incf fired)) 0.05)
        (unmount fiber)
        (sleep 0.15)
        (is (zerop fired))))))

(test an-interval-runs-until-the-service-that-owns-it-goes-away
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((fired 0))
        (timer-interval service (lambda () (incf fired)) 0.02)
        (sleep 0.15)
        (is (>= fired 2))
        (unmount fiber)
        (let ((after (progn (sleep 0.1) fired)))
          ;; the count may have moved while the dispose ran, but not after it
          (sleep 0.1)
          (is (= after fired)))))))

;;; ---------------------------------------------------------------------------
;;; The two forms that block instead of awaiting
;;; ---------------------------------------------------------------------------

(test a-wait-blocks-for-its-delay
  ;; The original's `timeout(delay)' returns a promise; the synchronous
  ;; counterpart of awaiting it is to block.
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((before (seconds)))
        (is (null (timer-timeout service 0.05)))     ; the overload reads a number
        (is (>= (- (seconds) before) 0.05)))
      (unmount fiber))))

(test a-wait-ends-early-when-its-service-goes-away
  ;; DEACTIVATE aborts the service lifetime, which is what the original's promise
  ;; rejects on, so the wait signals here rather than returning.
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      ;; a timer interrupt ends the wait while the body is blocked in it
      (timer-timeout service (lambda () (fiber-dispose fiber)) 0.02)
      (let ((condition (handler-case (progn (timer-wait service 5) nil)
                         (error (condition) condition))))
        (is (not (null condition)))
        (is (search "has been disposed" (princ-to-string condition)))))))

(test a-ticker-ticks-until-it-is-stopped
  ;; The original's `interval(delay)' returns an async iterator a `for await' loop
  ;; drives; the ticker blocks per tick instead.
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((ticker (timer-interval service 0.03))) ; the overload reads a number
        (is (ticker-p ticker))
        (let ((ticks 0)
              (before (seconds)))
          (loop while (and (< ticks 3) (ticker-next ticker))
                do (incf ticks))
          (is (= 3 ticks))
          ;; three ticks cannot finish before 0.09 s pass.  SECONDS answers a
          ;; single float, so a 1 ms representation allowance keeps the lower
          ;; bound meaningful without turning a correct tick into a flake.
          (is (>= (- (seconds) before) (- 0.09 0.001)))
          (ticker-stop ticker)
          ;; a stopped ticker answers NIL at once rather than waiting for a tick
          (is (null (ticker-next ticker)))
          (is (null (ticker-next ticker)))))
      (unmount fiber))))

(test a-ticker-stops-when-its-service-goes-away
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((ticker (timer-ticks service 0.03))
            (seen 0))
        (timer-timeout service (lambda () (fiber-dispose fiber)) 0.05)
        ;; the loop ends because the ticker stopped, not because a count ran out
        (loop while (ticker-next ticker) do (incf seen))
        (is (<= 1 seen 2))))))

(test a-ticker-drops-the-ticks-that-fall-while-the-consumer-is-away
  ;; The original's iterator resolves only the promise its loop is already
  ;; awaiting, so a body that runs for several delays meets the next boundary once.
  ;; Replaying the missed ticks instead is what this case distinguishes: a slow
  ;; consumer would then be answered several times per iteration.
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let* ((delay 0.05)
             (ticker (timer-ticks service delay))
             (ticks 0)
             (before (seconds)))
        ;; 0.2 s per tick against a 0.05 s delay: in 0.8 s the dropped-ticks rule
        ;; meets about four boundaries, while replaying them would answer about ten.
        (loop while (and (< ticks 20) (< (- (seconds) before) 0.8))
              do (if (ticker-next ticker)
                     (progn (incf ticks) (sleep 0.2))
                     (return)))
        (is (<= 2 ticks 6)
            "a slow consumer meets the boundaries that pass, not every tick it missed")
        (ticker-stop ticker))
      (unmount fiber))))

;;; ---------------------------------------------------------------------------
;;; Throttle and debounce
;;; ---------------------------------------------------------------------------

(test a-throttled-helper-runs-the-first-call-and-then-a-trailing-one
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((calls '()))
        (let ((throttled (timer-throttle service
                                         (lambda () (push :call calls)) 0.05)))
          (loop repeat 3 do (funcall (scheduled-call throttled)))
          ;; the first call is immediate, the two that followed within the delay
          ;; wait
          (is (equal '(:call) calls))
          (sleep 0.2)
          (is (equal '(:call :call) calls))))
      (unmount fiber))))

(test a-throttled-helper-can-refuse-the-trailing-call
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((calls '()))
        (let ((throttled (timer-throttle service
                                         (lambda () (push :call calls)) 0.05 t)))
          (funcall (scheduled-call throttled))
          (funcall (scheduled-call throttled))
          (sleep 0.2)
          (is (equal '(:call) calls))))
      (unmount fiber))))

(test a-disposed-throttle-never-runs-again
  ;; timer 1.1.7 moved the disposal guard into the wrapper: a helper that outlives
  ;; its service must not schedule, and a throttle must not run its immediate
  ;; branch either.  The call below would land inside the delay window and run at
  ;; once.
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((calls '()))
        (let ((throttled (timer-throttle service
                                         (lambda () (push :call calls)) 0.05)))
          (funcall (scheduled-call throttled))
          (funcall (scheduled-dispose throttled))
          (funcall (scheduled-call throttled))
          (sleep 0.2)
          (is (equal '(:call) calls))))
      (unmount fiber))))

(test a-debounced-helper-runs-once-after-the-calls-stop
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((calls '()))
        (let ((debounced (timer-debounce service
                                         (lambda () (push :call calls)) 0.05)))
          (loop repeat 3
                do (funcall (scheduled-call debounced))
                   (sleep 0.01))
          ;; each call restarted the wait, so nothing has run yet
          (is (null calls))
          (sleep 0.2)
          (is (equal '(:call) calls))))
      (unmount fiber))))

(test a-throttled-helper-is-cancelled-by-its-disposer
  (let ((ctx (make-context)))
    (multiple-value-bind (service fiber) (mount-timer ctx)
      (let ((calls '()))
        (let ((throttled (timer-throttle service
                                         (lambda () (push :call calls)) 0.05)))
          (funcall (scheduled-call throttled))
          (funcall (scheduled-call throttled))
          ;; the trailing call is pending; the helper's own disposer takes it away,
          ;; which is the same cancellation the service's registration list performs
          ;; when the mounted fiber is disposed
          (funcall (scheduled-dispose throttled))
          (sleep 0.2)
          (is (equal '(:call) calls))))
      (unmount fiber))))
