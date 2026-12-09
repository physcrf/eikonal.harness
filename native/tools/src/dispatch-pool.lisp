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

(in-package #:eikonal.harness.native.tools)

(alexandria:define-constant +default-max-parallel-tool-calls+ 10
  :test #'equalp
  :documentation "The group cap a deployment gets when it configures none.

The agent loop's configuration states it (`maxParallelToolCalls'), and the pool
reads it through a thunk so a committed settings change caps the next group.")

(alexandria:define-constant +dispatch-carriers+ (list 'eikonal.harness.native.agent::*initiator-scope*)
  :test #'equalp
  :documentation "The dynamic bindings a dispatched tool call must see, as special variables.

`*INITIATOR-SCOPE*' is the only one.  A worker thread starts with its global
value, which would resolve every dispatched call's tool definition against no
initiator at all, so the submitting thread's value is carried across by hand.")

(defparameter *dispatch-timeout-seconds*
    (/ (+ eikonal.harness.util.timeout:+default-tool-timeout-ms+
          eikonal.harness.util.timeout:+dispatch-timeout-margin-ms+)
       1000)
  "How long one parallel tool group waits without a settled dispatch before it gives up.

A tool body that never returns would otherwise block the group — and the whole
turn — forever, because this port has no idle watchdog to abort a stalled request
(see the file header of `session-log-deepseek` and the eikonal chat watchdog): the
turn would never reach `turn/end' and the surface would show nothing.  On expiry
the group fails with `DISPATCH-TIMEOUT-ERROR` and the turn ends, so a hung body
costs one bounded wait and a visible error instead of a silent dead turn.

The group waits `+DISPATCH-TIMEOUT-MARGIN-MS+` longer than the tool budget
(`+DEFAULT-TOOL-TIMEOUT-MS+`, 600 s), so the structured per-tool timeout is the
failure the caller normally sees, not this group guard.  The constants live in
`EIKONAL.HARNESS.UTIL.TIMEOUT` because both the dispatch pool and the timeout
policy read them; 180 s vs 600 s was a real inconsistency (RH1.1).  A real tool
that runs this long without producing any result is indistinguishable from a
hung one without a live stack; raise the shared budget for a deployment whose
tools legitimately run longer.  A `DEFPARAMETER` rather than a slot because the
group runs on whatever thread drove the turn, and a test rebinds it globally to
reach the expiry path quickly.")

(defvar *dispatch-worker* nil
  "Bound to T inside a pooled tool body.

A tool body already running on a pool worker must not submit a nested group's
calls back to the same pool: with every worker occupied by a parent body, the
nested submissions would queue forever while their submitters block on
RECEIVE-RESULT.  The batch scheduler reads this binding and runs a nested group
inline instead (one call at a time on the current worker), which is the
deadlock-free reading of the same work.  NIL on the turn thread.")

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
  ;; A thunk, for the same reason LIMIT is one: a settings change must cap the
  ;; next group without rebuilding the pool.
  (timeout nil :type (or null function))
  (carriers +dispatch-carriers+ :type list)
  (lock (eikonal.harness.threads:make-mutex :name "dsh tools dispatch pool") :read-only t)
  (kernel nil))

(defun make-dispatch-pool (&key limit timeout (carriers +dispatch-carriers+))
  "A worker pool whose concurrency cap and dispatch timeout are thunks.

LIMIT defaults to the deployment default, so a pool built outside the service
still bounds a group the way an unconfigured deployment does.  TIMEOUT defaults
to `*DISPATCH-TIMEOUT-SECONDS*'."
  (%make-dispatch-pool
   :limit (or limit (lambda () +default-max-parallel-tool-calls+))
   :timeout (or timeout (lambda () *dispatch-timeout-seconds*))
   :carriers carriers))

(defun dispatch-pool-timeout-seconds (pool)
  "POOL's current dispatch timeout in seconds; the global default when POOL is NIL."
  (if pool
      (funcall (%pool-timeout pool))
      *dispatch-timeout-seconds*))

(defun %pool-kernel-of (pool)
  "POOL's kernel, built the first time a group asks for one.

The worker count is the cap in force at that moment.  The mutex covers the build
itself, so two agents racing into their first concurrent group share one kernel
rather than leaking a second."
  (eikonal.harness.threads:with-mutex ((%pool-lock pool))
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

(defun dispatch-pool-submit (pool channel key thunk &key category)
  "Run THUNK on POOL's workers, reporting its answer against KEY on CHANNEL.

Answers CHANNEL, so a caller can write the submit and the receive as one
expression.  The submitter's CARRIERS are snapshotted here, on this thread, before
the task is queued; the worker re-establishes them for the extent of THUNK.

CATEGORY is the lparallel task category the submission carries, so
`DISPATCH-POOL-CANCEL-GROUP' can kill exactly one group's running bodies instead of
every task on the kernel.  NIL uses lparallel's `:default' category."
  (let ((bindings (loop for name in (%pool-carriers pool)
                        collect (cons name (symbol-value name)))))
    (let ((lparallel:*task-category* (or category :default)))
      (lparallel:submit-task
       channel
       (lambda ()
         (progv (mapcar #'car bindings) (mapcar #'cdr bindings)
           (let ((*dispatch-worker* t))
             (cons key
                   (handler-case (cons :settled (funcall thunk))
                     (error (condition) (cons :failed condition)))))))))
    channel))

(defun dispatch-pool-cancel-group (pool category)
  "Kill every currently-running task on POOL whose category is CATEGORY.

This is the non-cooperative half of a group ending early: a body that ignores the
abort signal (or a tool that never checks it) is interrupted by lparallel and its
worker thread is replaced.  Pending tasks are not affected; submissions never
exceed the in-flight cap, so a group normally has none.

Answers the number of killed tasks (0 when nothing was running).  CATEGORY NIL is a
no-op: killing the `:default' category would take out unrelated work."
  (when (and category pool)
    (let ((kernel (%pool-kernel pool)))
      (when kernel
        (let ((lparallel:*kernel* kernel))
          (lparallel:kill-tasks category))))))

(defun dispatch-pool-receive (channel)
  "The next settled submission on CHANNEL, as `(KEY :SETTLED . VALUE)' or
`(KEY :FAILED . CONDITION)'."
  (lparallel:receive-result channel))

(defun dispatch-pool-try-receive (channel
                                  &optional (timeout *dispatch-timeout-seconds*))
  "One bounded receive on CHANNEL: (VALUES REPORT T), or (VALUES NIL NIL) on TIMEOUT.

The bounded sibling of DISPATCH-POOL-RECEIVE.  It answers as soon as any
submission settles and gives up after TIMEOUT seconds with nothing, which is what
lets a group tell a hung body from a merely slow one."
  (lparallel:try-receive-result channel :timeout timeout))

(defparameter *dump-thread-backtraces-on-timeout* t
  "Whether a dispatch timeout dumps every thread's backtrace to `*error-output*'.

On by default: the dump is half the reason this bound exists — it turns a silent
dead turn into a captured stack.  Bind it to NIL where interrupting every thread
and the resulting output would be disruptive, such as a test run.")

(defun dump-all-thread-backtraces ()
  "Best-effort: print every live thread's backtrace to `*error-output*'.

Each thread is interrupted so it prints its own stack — the only view of a
blocked or deadlocked process that needs no external debugger, since ptrace is
often unavailable.  The thread that is stuck inside a tool body, and every other
thread, are all included; together they name where the body (or the lock it wants)
is held.  A thread that does not answer within its slice contributes nothing, and
no failure here may disturb the caller: this is a diagnostic, run from the
expiry path of a group that has already failed.  Does nothing when
`*DUMP-THREAD-BACKTRACES-ON-TIMEOUT*' is NIL."
  (when *dump-thread-backtraces-on-timeout*
    (let ((self (handler-case (progn (eikonal.harness.threads:current-thread)) (error (condition) (declare (ignore condition)) nil))))
      (dolist (thread (handler-case (progn (eikonal.harness.threads:all-threads)) (error (condition) (declare (ignore condition)) nil)))
        (unless (eq thread self)
          (let ((done (list nil)))
            (handler-case (progn (eikonal.harness.threads:interrupt-thread
              thread
              (lambda ()
                (handler-case (progn (format *error-output* "~&--- thread ~a ---~%"
                         (or (handler-case (progn (eikonal.harness.threads:thread-name thread)) (error (condition) (declare (ignore condition)) nil)) thread))
                 (sb-debug:print-backtrace :stream *error-output* :count 100)
                 (finish-output *error-output*)
                 (setf (car done) t))
                  (error (condition)
                    (declare (ignore condition))
                    nil)))))
              (error (condition)
                (declare (ignore condition))
                nil))
            ;; Short grace per thread: a whole dump over ten-plus threads must stay
            ;; quick, and a thread that cannot answer is exactly the interesting one.
            (loop repeat 5 until (car done) do (sleep 0.1))))))))

(defun dispatch-pool-dispose (pool)
  "End POOL's workers, and answer NIL.

Idempotent, and silent for a pool whose kernel was never built — an agent that ran
no parallel tool has no thread to join.  `END-KERNEL' reads the dynamic variable
rather than an argument, so it is bound for the call."
  (let ((kernel (%pool-kernel pool)))
    (when kernel
      (setf (%pool-kernel pool) nil)
      (let ((lparallel:*kernel* kernel))
        ;; Do not wait: a body that outlived its timeout still owns a worker, and
        ;; §4.11 deliberately leaves such a body running rather than killing it.
        ;; Waiting here would block the unloading thread forever; the shutdown
        ;; manager keeps waiting on its own.
        (lparallel:end-kernel :wait nil))))
  nil)
