;;;; dispatch-pool.lisp --- the workers one agent step's parallel calls run on
;;;;
;;;; Port of the pool half of @deepseek-ai/dsh-agent-loop (src/tool-calls.ts).
;;;;
;;;; Upstream starts each parallel-safe call into a bounded rolling pool and
;;;; settles them one at a time with `Promise.race'.  The calls are ordinary async
;;;; functions there, so the pool is really only the bookkeeping that says how many
;;;; of them the scheduler let be in flight.  A Common Lisp port has no ambient
;;;; event loop to interleave them on, so the pool is explicit: lparallel supplies
;;;; the workers, the scheduler keeps the accounting, and every durable row stays
;;;; on the calling thread.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The kernel's worker count is fixed when the pool is first used
;;;;     `maxParallelToolCalls' bounds a group's in-flight count, and that bound is
;;;;     read per group through LIMIT so a committed settings change still caps the
;;;;     next group.  The worker count is a different thing: `make-kernel' and
;;;;     `end-kernel' each cost a thread, so the kernel is built once, with as many
;;;;     workers as the cap asked for at that moment.  A group whose cap later
;;;;     exceeds the worker count queues its surplus — `SUBMIT-TASK' never refuses a
;;;;     submission, the surplus simply starts as an earlier body settles.  The
;;;;     only visible difference is a group that runs in fewer lanes than its cap.
;;;;
;;;;   A channel belongs to one group
;;;;     `RECEIVE-RESULT' answers whichever submission settled first, so one channel
;;;;     shared across groups would settle a call into the wrong group's cursor.
;;;;     Each group opens its own channel, and a channel outlives nothing.
;;;;
;;;;   A worker inherits only what was snapshotted
;;;;     An SBCL thread, and so an lparallel worker, begins with the global value of
;;;;     every special variable: `make-kernel's own `bindings' alist is established
;;;;     once per worker, not per task.  The one binding a dispatched body reads is
;;;;     `*INITIATOR-SCOPE*', which the tool registry consults to decide whose
;;;;     definition the call resolves through; it is captured on the submitting
;;;;     thread and re-established inside the worker with PROGV.  Everything else a
;;;;     body needs is an argument or a context it was handed.
;;;;
;;;;   A failure comes back as a value
;;;;     `RECEIVE-RESULT' unwraps an lparallel-wrapped error and re-signals it on
;;;;     the receiving thread, which would leave the scheduler unable to say WHICH
;;;;     call failed.  The worker catches its own body instead and reports
;;;;     `(:FAILED condition)' against a key the scheduler chose, so the failure can
;;;;     be recorded against the call that produced it and the rest still drained.
;;;;
;;;;   The lock is SBCL's
;;;;     The kernel slot is filled under a mutex because two agents of one service
;;;;     can reach their first concurrent group at the same time, and a duplicate
;;;;     kernel would leak a thread per racing caller.  lparallel keeps its own
;;;;     locking in a package it does not export, and this port is SBCL-targeted
;;;;     already (cordis-timer's `sb-ext:make-timer' is the deliberate
;;;;     precedent), so the mutex is spelled `sb-thread'.

(in-package #:dsh.core.agent-loop)

(defparameter +dispatch-carriers+
  ;; Spelled with its home package because the variable is private to
  ;; DSH.CORE.AGENT: an unqualified name here would intern a fresh, unbound
  ;; symbol in this package and the snapshot below would fail at run time.
  (list 'dsh.core.agent::*initiator-scope*)
  "The dynamic bindings a dispatched tool call must see, as special variables.

`*INITIATOR-SCOPE*' is the only one.  A worker thread starts with its global
value, which would resolve every dispatched call's tool definition against no
initiator at all, so the submitting thread's value is carried across by hand.")

(defstruct (dispatch-pool (:constructor %make-dispatch-pool)
                          (:conc-name %pool-)
                          (:copier nil))
  "The workers one loop's parallel-safe dispatches run on.

LIMIT is a thunk answering the cap to bound a group by, not the cap itself, so a
settings change committed between two groups is observed by the second one.
CARRIERS are the special variables each submission snapshots.  KERNEL is NIL until
the first concurrent group asks for one, which is why an agent that never runs a
parallel tool never pays for a thread."
  (limit nil :type (or null function))
  (carriers +dispatch-carriers+ :type list)
  (lock (sb-thread:make-mutex :name "dsh agent-loop dispatch pool") :read-only t)
  (kernel nil))

(defun make-dispatch-pool (&key limit (carriers +dispatch-carriers+))
  "A worker pool whose concurrency cap is read by calling LIMIT.

LIMIT defaults to the deployment default, so a pool built outside the service
still bounds a group the way an unconfigured deployment does."
  (%make-dispatch-pool
   :limit (or limit (lambda () +default-max-parallel-tool-calls+))
   :carriers carriers))

(defun %pool-kernel-of (pool)
  "POOL's kernel, built the first time a group asks for one.

The worker count is the cap in force at that moment.  The mutex covers the build
itself, so two agents racing into their first concurrent group share one kernel
rather than leaking a second."
  (sb-thread:with-mutex ((%pool-lock pool))
    (or (%pool-kernel pool)
        (setf (%pool-kernel pool)
              (lparallel:make-kernel (max 1 (funcall (%pool-limit pool)))
                                     :name "dsh agent-loop dispatch")))))

(defun dispatch-pool-open (pool)
  "Open one group's channel on POOL's kernel.

A channel stores the kernel it was made on, which is why `*KERNEL*' is bound
around the construction: `MAKE-CHANNEL' reads the dynamic variable, while
`SUBMIT-TASK' reads the channel."
  (let ((lparallel:*kernel* (%pool-kernel-of pool)))
    (lparallel:make-channel)))

(defun dispatch-pool-submit (pool channel key thunk)
  "Run THUNK on POOL's workers, reporting its answer against KEY on CHANNEL.

Answers CHANNEL, so a caller can write the submit and the receive as one
expression.  The submitter's CARRIERS are snapshotted here, on this thread, before
the task is queued; the worker re-establishes them for the extent of THUNK."
  (let ((bindings (loop for name in (%pool-carriers pool)
                        collect (cons name (symbol-value name)))))
    (lparallel:submit-task
     channel
     (lambda ()
       (progv (mapcar #'car bindings) (mapcar #'cdr bindings)
         (cons key
               (handler-case (cons :settled (funcall thunk))
                 (error (condition) (cons :failed condition)))))))
    channel))

(defun dispatch-pool-receive (channel)
  "The next settled submission on CHANNEL, as `(KEY :SETTLED . VALUE)' or
`(KEY :FAILED . CONDITION)'."
  (lparallel:receive-result channel))

(defun dispatch-pool-dispose (pool)
  "End POOL's workers, and answer NIL.

Idempotent, and silent for a pool whose kernel was never built — an agent that ran
no parallel tool has no thread to join.  `END-KERNEL' reads the dynamic variable
rather than an argument, so it is bound for the call."
  (let ((kernel (%pool-kernel pool)))
    (when kernel
      (setf (%pool-kernel pool) nil)
      (let ((lparallel:*kernel* kernel))
        (lparallel:end-kernel :wait t))))
  nil)