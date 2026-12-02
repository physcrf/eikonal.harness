;;;; completion.lisp --- the synchronous stand-in for a producer's `done' promise
;;;;
;;;; `JobHooks.done' is `Promise<JobOutcome>' upstream: a producer settles it when
;;;; it releases its resources, and the registry attaches a continuation that
;;;; records the outcome.  This port has no event loop and no promise, so a
;;;; completion is the object the promise stood for, and its three uses are the
;;;; three a promise has here:
;;;;
;;;;   * a producer settles it (`resolve' / `reject'),
;;;;   * a consumer subscribes with a continuation that runs at settlement — on
;;;;     the thread that settles, which for a background process is the process
;;;;     watcher's own thread, exactly as the registry's `done.then(...)' runs as a
;;;;     microtask there,
;;;;   * a consumer blocks until it settles, with an optional bound (what
;;;;     `await' was).
;;;;
;;;; Six differences from the original's promise:
;;;;
;;;;   Settlement is a function that runs listeners on the settling thread
;;;;     `promise.then' schedules its continuation as a microtask; here the
;;;;     listener runs inside the settling call.  A listener that wants the
;;;;     original's deferred ordering would have to hand the work to a thread,
;;;;     which is what the port's producers already do.
;;;;   Fulfilment and rejection are two calls, and a listener sees both
;;;;     `resolve' and `reject' are JOB-COMPLETION-SETTLE and JOB-COMPLETION-FAIL.
;;;;     A listener receives `(values VALUE ERROR)': exactly one is non-NIL, which
;;;;     is what `then(onFulfilled, onRejected)' told apart by callback identity.
;;;;   First settlement wins
;;;;     As a promise settles once, later settle and fail calls are no-ops.
;;;;   `await' is a blocking read
;;;;     JOB-COMPLETION-AWAIT waits on a condition variable and answers the settled
;;;;     pair plus whether it settled before a bound; there is no `await' keyword.
;;;;   The listeners are snapshotted before they run
;;;;     Registering a listener while a settlement is announcing is not reached by
;;;;     that settlement, which is the same one-pass guarantee `then' gives.
;;;;   The lock is the port's own
;;;;     A promise needs no lock because the host serializes its microtasks; a
;;;;     Common Lisp completion is settled and awaited from different threads, so
;;;;     its state is guarded by a mutex and its awaiters by a condition variable.

(in-package #:eikonal.harness.native.jobs)

(defstruct (job-completion (:constructor %make-job-completion))
  "One settle-once latch carrying a value or an error, with subscribers.

STATE is :PENDING, :FULFILLED, or :REJECTED.  VALUE and ERROR hold the settlement;
LISTENERS holds one token per subscriber, whose continuation is called at
settlement.  LOCK guards all four and QUEUE wakes the awaiters."
  (lock (eikonal.harness.threads:make-mutex :name "job completion"))
  (queue (eikonal.harness.threads:make-waitqueue :name "job completion"))
  (state :pending)
  (value nil)
  (error nil)
  (listeners '()))

(defun make-job-completion ()
  "Return one unsettled completion."
  (%make-job-completion))

(defun job-completion-settled-p (completion)
  "Whether COMPLETION has settled, either way."
  (not (eq (job-completion-state completion) :pending)))

(defun %settle-completion (completion state value error)
  "Record the first settlement, wake the awaiters, then run the listeners.

The listeners are snapshotted under the lock and called after it is released, so a
listener may settle another completion — and so a listener that awaits the
completion it was woken by does not deadlock."
  (let ((listeners nil))
    (eikonal.harness.threads:with-mutex ((job-completion-lock completion))
      (when (eq (job-completion-state completion) :pending)
        (setf (job-completion-state completion) state
              (job-completion-value completion) value
              (job-completion-error completion) error)
        (setf listeners (job-completion-listeners completion)
              (job-completion-listeners completion) '())
        (eikonal.harness.threads:condition-broadcast (job-completion-queue completion))))
    ;; In registration order, which is the order `then' would run them.
    (dolist (token (reverse listeners))
      (funcall (cdr token) value error)))
  completion)

(defun job-completion-settle (completion value)
  "Fulfil COMPLETION with VALUE, a no-op once it has settled."
  (%settle-completion completion :fulfilled value nil))

(defun job-completion-fail (completion error)
  "Reject COMPLETION with ERROR, a no-op once it has settled."
  (%settle-completion completion :rejected nil error))

(defun job-completion-listen (completion listener)
  "Call LISTENER with the settlement of COMPLETION, and answer an unsubscribe.

LISTENER receives `(values VALUE ERROR)'.  A completion that has already settled
calls it at once, which is what makes a late subscription see a settled producer."
  (let ((token (cons nil listener))
        (settled nil))
    (eikonal.harness.threads:with-mutex ((job-completion-lock completion))
      (if (eq (job-completion-state completion) :pending)
          (push token (job-completion-listeners completion))
          (setf settled t)))
    (when settled
      (funcall listener (job-completion-value completion)
               (job-completion-error completion)))
    (lambda ()
      (eikonal.harness.threads:with-mutex ((job-completion-lock completion))
        (setf (job-completion-listeners completion)
              (remove token (job-completion-listeners completion) :test #'eq)))
      nil)))

(defun job-completion-await (completion &optional timeout-seconds)
  "Block until COMPLETION settles, or until TIMEOUT-SECONDS passes.

Answers three values: the fulfilled VALUE, the rejection ERROR, and whether it
settled before the bound.  A timeout answers `(values nil nil nil)'.  TIMEOUT-SECONDS
of NIL waits without a bound."
  (eikonal.harness.threads:with-mutex ((job-completion-lock completion))
    (loop
      (unless (eq (job-completion-state completion) :pending)
        (return (values (job-completion-value completion)
                        (job-completion-error completion)
                        t)))
      (if timeout-seconds
          (unless (eikonal.harness.threads:condition-wait (job-completion-queue completion)
                                            (job-completion-lock completion)
                                            :timeout timeout-seconds)
            ;; Woken by no settlement: the bound elapsed, or this is a spurious
            ;; wakeup.  Either way, check the state once more before giving up.
            (when (eq (job-completion-state completion) :pending)
              (return (values nil nil nil))))
          (eikonal.harness.threads:condition-wait (job-completion-queue completion)
                                    (job-completion-lock completion))))))
