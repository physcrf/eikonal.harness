;;;; spawn.lisp --- process plumbing for the local subprocess service
;;;;
;;;; Port of `subprocess/subprocess-local/src/spawn.ts' and of the launch half of
;;;; `index.ts'.  One spawn request becomes a live handle: per-stream stdio
;;;; dispositions, tail-keep collection with spill files, provider-owned
;;;; process-group signalling, and a termination ladder that stages TERM before
;;;; KILL.
;;;;
;;;; Nine differences from the original:
;;;;
;;;;   Only the fallback path is ported
;;;;     Upstream selects between a Linux user-scope runner, a Windows job, and
;;;;     the plain detached-process-group fallback, and `fallbackOwner' is the
;;;;     shape all three bind to.  `linux-scope.ts', `windows-job.ts', and the
;;;;     runner family (`spawn-runner.ts', `runner-launch.ts', `runner-protocol.ts',
;;;;     `managed-owner.ts', `process-inspector.ts`, `linux-execve.ts',
;;;;     `shell-activity.ts', the Windows inspectors) exist to give the child a
;;;;     container the kernel can enumerate: a systemd scope, a job object, a
;;;;     supervisor process.  This port has only the process group, which is the
;;;;     fallback's own managed range and the one upstream already documents as
;;;;     its weaker mode.  Nothing here is a stub: the fallback is a complete
;;;;     owner, and the weaker containment is real rather than pretended — a
;;;;     descendant that leaves the group is not observed by anything.
;;;;
;;;;   The program is resolved before the launch, not by it
;;;;     `spawn(program, args, { env })' lets Node search the child's PATH and
;;;;     report ENOENT asynchronously through the child's `error' event.  SBCL's
;;;;     runner does not search at all once `:search' is off, and the seam's own
;;;;     SUBPROCESS-RESOLVE-EXECUTABLE is the lookup this provider is supposed to
;;;;     answer.  The launch therefore resolves `argv[0]' first, which moves a
;;;;     missing program from a rejected `done' to a synchronous signal from
;;;;     SPAWN.  The seam records that a spawn failure is signalled either from the
;;;;     spawn or from `done', so both are inside the contract.
;;;;
;;;;   `targetEnvironment' is not ported, but its refusals are
;;;;     It materializes the child environment and rejects a NUL in argv, in the
;;;;     directory, or in an environment name or value.  Only the materialization
;;;;     half is dropped: `VALIDATE-SUBPROCESS-SPEC' and `%LAUNCH' make the same
;;;;     refusals (NUL-IN-SPAWN-INPUT-ERROR), because the original calls
;;;;     `targetEnvironment' unconditionally rather than only for the containment
;;;;     launches — the checks are a side effect every path needs.  Environment
;;;;     materialization here is CHILD-ENV plus %CONTROL-ENVIRONMENT.
;;;;
;;;;   The control channel is refused rather than reserved
;;;;     `spawn' pads Node's stdio tuple out to descriptor seven and asks Node for
;;;;     an extra pipe; the child opens it with OPEN-INHERITED-CONTROL-CHANNEL.
;;;;     Reserving a numbered descriptor in a Common Lisp parent is not something
;;;;     this substrate offers -- see CONTROL-CHANNEL-UNAVAILABLE-ERROR -- so a
;;;;     spec that asks for one is refused, and the marker that would authorize it
;;;;     is still rejected by %CONTROL-ENVIRONMENT.
;;;;
;;;;   Pipes are made here, not by the runner
;;;;     `:output :stream' would hand back a stream SBCL made, and SBCL makes it a
;;;;     character stream.  The seam wants binary streams for stdout and stderr, so
;;;;     each pipe is created with SB-POSIX:PIPE and only its child end is handed to
;;;;     the runner; the parent end stays an octet stream this file owns.  For a
;;;;     collected stream the parent end is a bare descriptor, made non-blocking
;;;;     and read by %READER-LOOP, so a stop request is noticed within one poll
;;;;     instead of waiting for a writer that a survivor may never close.
;;;;
;;;;   A promise is a blocking call, and the pipe drain is a poll
;;;;     `done' is a promise resolved once the command settles and the collected
;;;;     streams end, racing a grace timer; here a waiter thread blocks on the
;;;;     process and then polls the readers to EOF within the same grace.  A
;;;;     pipe-mode stream's `end' event is not observed at all: it belongs to the
;;;;     caller and a Common Lisp stream has no such event, so `done' answers at
;;;;     direct settlement for those and the caller's own reads are unaffected.
;;;;     That is strictly quicker than the original, which can hold `done' open
;;;;     for the whole grace when a caller never drains the stream it owns.
;;;;
;;;;   A timer becomes a thread
;;;;     `setTimeout(…, spec.graceMs)' stages the KILL and the drain bound.  There
;;;;     is no event loop here, so each is a short-lived thread that sleeps; both
;;;;     can end early, which is why they poll a latch rather than sleeping
;;;;     unconditionally.
;;;;
;;;;   The host exit hook is registered by the service, not by the launch
;;;;     `process.prependListener("exit", …)' is the service's, and so is the
;;;;     effect that owns it; see INDEX.LISP.
;;;;
;;;;   An outcome's signal is one of five keywords
;;;;     Node names signals as strings (`SIGKILL') and the seam's vocabulary has a
;;;;     five-member keyword set.  %OUTCOME maps the five and answers NIL above
;;;;     them, which stays inside the vocabulary the seam declares rather than
;;;;     inventing a spelling for SIGSEGV.

(in-package #:eikonal.harness.subprocess.subprocess-local)

(alexandria:define-constant +read-poll-seconds+ 0.005
  :test #'equalp
  :documentation "How long a collected reader sleeps after an empty non-blocking read.

The original's stream events arrive without polling; a descriptor does not, so the
loop polls.  The cost is bounded by one sleep per empty read on a stream that is
being collected, and the benefit is that a stop request ends the reader within one
interval rather than waiting for an end-of-file a survivor may never produce.")

(alexandria:define-constant +tick-seconds+ 0.015
  :test #'equalp
  :documentation "The liveness-poll cadence of the managed-range wait, which is upstream's
`sleepMs(15)'.")

(defconstant +collect-chunk-bytes+ (* 64 1024)
  "The largest read one collected reader makes at a time.

Node's `Readable' hands over at most its 64 KiB high-water mark per `data' event,
so a read of the same size produces the same chunking and therefore the same
retained-window arithmetic.")

(defconstant +reader-join-seconds+ 1
  "How long a settlement waits for a collected reader to notice its stop.

The reader polls every +READ-POLL-SECONDS+, so this is two orders of magnitude of
headroom rather than a real bound on anything.")

;;; ---------------------------------------------------------------------------
;;; The child environment
;;; ---------------------------------------------------------------------------

(defun child-env (extra)
  "The scrubbed parent environment with EXTRA merged over it.

EXTRA is the spec's own alist of (NAME . VALUE) pairs.  A string value deliberately
overrides or restores an entry, and a NIL value is a tombstone that removes an
ordinary ambient entry from the child, which is what Node's `{ ...env, ...extra }'
plus its own `undefined' handling do.

Names are compared exactly, as JavaScript's object keys are.  The Windows branch
upstream compares them case-insensitively; that branch is not ported."
  (let ((kept (remove-if (lambda (entry)
                           (member (car entry) extra :key #'car :test #'string=))
                         (copy-alist (scrubbed-parent-env))))
        (added '()))
    (dolist (entry extra)
      (unless (null (cdr entry))
        (push entry added)))
    (nconc kept (nreverse added))))

(defun %environment-value (env name)
  "The value of NAME in the alist ENV, or NIL.

Compared exactly, since a POSIX environment name is case-sensitive; the original's
case-insensitive reading is the Windows branch, which is not ported.

It lives here rather than beside the executable lookup that also reads it, because
SHELL-ACTIVITY.LISP reads the launch environment and is compiled before INDEX.LISP."
  (cdr (assoc name env :test #'string=)))

(defun %control-environment (env control)
  "ENV with the control-channel launch marker stamped, or a refusal.

A caller that supplies the reserved name is refused before anything else, which is
what keeps the provider's own marker from being forged.  When CONTROL asks for the
channel this port cannot reserve it, so the request is refused rather than answered
with a descriptor that never carries a byte; see
CONTROL-CHANNEL-UNAVAILABLE-ERROR."
  (dolist (entry env)
    (when (and (string-equal (car entry) +subprocess-control-env+)
               (cdr entry))
      (error 'reserved-control-marker-error :name (car entry))))
  (when (eq control :pipe)
    (error 'control-channel-unavailable-error))
  env)

;;; ---------------------------------------------------------------------------
;;; Synchronous validation
;;; ---------------------------------------------------------------------------

(defun %positive-finite-p (value)
  "Whether VALUE is a real number greater than zero with no infinity and no NaN.

The two float tests come first because SBCL traps those comparisons rather than
answering them; EIKONAL.HARNESS.UTIL.TIMEOUT:%POSITIVE-FINITE-NUMBER-P is the same predicate
and is not exported."
  (and (realp value)
       (if (floatp value)
           (and (not (sb-ext:float-nan-p value))
                (not (sb-ext:float-infinity-p value))
                (plusp value))
           (plusp value))))

(defun %nul-p (value)
  "Whether VALUE is a string carrying a null character.

SBCL hands a program, an argument, a directory, and an environment entry to the
platform as C strings, so a null would silently truncate the value there; the
original refuses one in `targetEnvironment'."
  (and (stringp value) (find #\Null value)))

(defun validate-subprocess-spec (spec)
  "Validate the synchronous portion of one spawn request, before any launch.

Signals INVALID-GRACE-ERROR, SPAWN-ABORTED-ERROR, INVALID-ARGV-ERROR, or
NUL-IN-SPAWN-INPUT-ERROR, which are the original's throws: grace, cancellation,
argv, then the null-byte checks its `targetEnvironment' makes."
  (unless (%positive-finite-p (spawn-spec-grace-ms spec))
    (error 'invalid-grace-error))
  (let* ((signal (spawn-spec-signal spec))
         (argv (spawn-spec-argv spec)))
    (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
      (error 'spawn-aborted-error
             :reason (eikonal.harness.util.timeout:abort-signal-reason signal)))
    (when (or (null argv) (zerop (length argv)) (zerop (length (aref argv 0))))
      (error 'invalid-argv-error))
    ;; The element names are the original's: `file' for the program and `args[i]'
    ;; for the rest.
    (loop for index from 0 below (length argv)
          do (when (%nul-p (aref argv index))
               (error 'nul-in-spawn-input-error
                      :field (if (zerop index)
                                 "file"
                                 (format nil "args[~d]" (1- index))))))
    (when (%nul-p (spawn-spec-cwd spec))
      (error 'nul-in-spawn-input-error :field "options.cwd")))
  spec)

(defun %throw-if-aborted (signal)
  "Re-signal SIGNAL's abort reason when it has aborted, and do nothing otherwise.

The original's `signal.throwIfAborted()'.  A caller-supplied reason is forwarded as
it stands — as a condition when it is one, and as its printed form otherwise —
which is the one refusal this port cannot give a class of its own."
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (let ((reason (eikonal.harness.util.timeout:abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error "~a" reason)))))

;;; ---------------------------------------------------------------------------
;;; Process-group signalling
;;; ---------------------------------------------------------------------------

(defun kill-group (pid signal)
  "Send SIGNAL to the process group PID leads, and never throw.

Delivery races the group's exit and may run on a thread the caller is not
watching, so a missing group is a no-op and every other failure is swallowed too.
That is the original's contract: `killGroup' documents swallowing, and the only
caller that could act on a failure is an idempotent teardown that has nothing
better to do with it.  SIGNAL is a signal number."
  (when pid
    (handler-case (sb-posix:kill (- pid) signal)
      (sb-posix:syscall-error () nil)))
  nil)

(defun %group-alive-p (pid)
  "Whether the process group PID leads still has a member, as far as signalling says.

Signal zero asks the kernel whether the group exists without delivering anything.
ESRCH is the group's absence; anything else — EPERM on a group this process does
not own — counts as present, which is the reading the original gives those two
codes.  A NIL PID is never alive."
  (and pid
       (handler-case (progn (sb-posix:kill (- pid) 0) t)
         (sb-posix:syscall-error (condition)
           (not (eql (sb-posix:syscall-errno condition) sb-posix:esrch))))))

(alexandria:define-constant +signal-keywords+ '((1 . :sighup) (2 . :sigint) (9 . :sigkill) (15 . :sigterm) (20 . :sigtstp))
  :test #'equalp
  :documentation "The five signals the seam's vocabulary names, by number.

+TERMINAL-SIGNALS+ in the seam holds exactly these; a process killed by any other
signal answers NIL, which the vocabulary admits and which keeps this port from
inventing a keyword the seam would not recognize.")

(defun %outcome (process)
  "PROCESS's settled outcome as `(:exit-code N :signal KEYWORD)'.

A process that ran to completion answers its exit code and no signal; one that was
killed answers no exit code and one of +SIGNAL-KEYWORDS+, or NIL when the signal is
outside that set.  Read only after the process has been waited on."
  (if (eq (sb-ext:process-status process) :exited)
      (list :exit-code (sb-ext:process-exit-code process) :signal nil)
      (list :exit-code nil
            :signal (cdr (assoc (sb-ext:process-exit-code process)
                                +signal-keywords+)))))

;;; ---------------------------------------------------------------------------
;;; The collected-output readers
;;; ---------------------------------------------------------------------------

(defclass %collect-reader ()
  ((collector :initarg :collector :reader %reader-collector)
   (fd :initarg :fd :reader %reader-fd)
   (stop-p :initform nil :accessor %reader-stop-p)
   (eof-p :initform nil :accessor %reader-eof-p)
   (thread :initform nil :accessor %reader-thread))
  (:documentation
   "One collected stream's descriptor and the thread draining it.

The descriptor is made non-blocking by its creator, so a read answers EAGAIN while
the stream is merely quiet and zero only at its end; that is what lets the thread
notice a stop request without waiting for an end-of-file."))

(defun %reader-loop (reader)
  "Drain READER's descriptor into its collector until end-of-file or a stop."
  (let ((buffer (make-array +collect-chunk-bytes+ :element-type '(unsigned-byte 8)))
        (fd (%reader-fd reader)))
    (loop
      (when (%reader-stop-p reader) (return))
      (let ((count (handler-case
                       (sb-sys:with-pinned-objects (buffer)
                         (sb-posix:read fd (sb-sys:vector-sap buffer)
                                        +collect-chunk-bytes+))
                     (sb-posix:syscall-error (condition)
                       (if (eql (sb-posix:syscall-errno condition) sb-posix:eagain)
                           :again
                           ;; A descriptor that cannot be read any further ends the
                           ;; stream: there is nothing left to collect, and the
                           ;; alternative is a thread that spins on the same error.
                           (return))))))
        (cond ((eq count :again) (sleep +read-poll-seconds+))
              ((zerop count)
               (setf (%reader-eof-p reader) t)
               (return))
              (t (collector-push (%reader-collector reader)
                                 (subseq buffer 0 count))))))))

(defun %start-collect-reader (fd collector)
  "Start draining FD into COLLECTOR and answer the reader."
  (let ((reader (make-instance '%collect-reader :fd fd :collector collector)))
    (setf (%reader-thread reader)
          (eikonal.harness.threads:make-thread (lambda () (%reader-loop reader))
                                 :name "subprocess collected reader"))
    reader))

(defun %stop-collect-reader (reader)
  "Ask READER to stop, wait briefly for it, and seal its collector.

A reader already at its end has nothing to stop.  A reader that is not is asked to
stop and then joined with a bound, so settlement cannot hang on a descriptor a
survivor still holds open — which is the state the original destroys the stream to
escape."
  (unless (%reader-eof-p reader)
    (setf (%reader-stop-p reader) t))
  (let ((thread (%reader-thread reader)))
    (when (and thread
               (eikonal.harness.threads:thread-alive-p thread)
               (not (eq thread (eikonal.harness.threads:current-thread))))
      (handler-case (eikonal.harness.threads:join-thread thread :timeout +reader-join-seconds+)
        (error () nil)))
    ;; The descriptor is this reader's alone.  It is closed once nothing can read
    ;; it again, so a long-lived harness does not leak one per collected stream; a
    ;; reader that outlived its join keeps its descriptor, because closing it would
    ;; free the number for someone else while that thread still reads it.
    (when (and thread (not (eikonal.harness.threads:thread-alive-p thread)))
      (handler-case (sb-posix:close (%reader-fd reader))
        (sb-posix:syscall-error () nil))))
  (%seal-spill (%reader-collector reader))
  nil)

;;; ---------------------------------------------------------------------------
;;; The handle
;;; ---------------------------------------------------------------------------

(defclass local-subprocess-handle (subprocess-handle)
  ((process :initarg :process :reader local-subprocess-handle-process)
   (pid :initarg :pid :reader local-subprocess-handle-pid)
   (grace-ms :initarg :grace-ms :reader local-subprocess-handle-grace-ms)
   (readers :initarg :readers :initform nil :reader local-subprocess-handle-readers)
   (outcome :initform nil :accessor %handle-outcome)
   (settled-p :initform nil :accessor %handle-settled-p)
   (range-exit-observed :initform nil :accessor %handle-range-exit-observed)
   (range-observation :initform nil :accessor %handle-range-observation)
   (termination-started :initform nil :accessor %handle-termination-started)
   (abort-listener :initform nil :accessor %handle-abort-listener)
   (lock :initform (eikonal.harness.threads:make-mutex :name "local subprocess handle")
         :reader %handle-lock)
   (done-queue :initform (eikonal.harness.threads:make-waitqueue
                          :name "local subprocess done")
               :reader %handle-done-queue))
  (:documentation
   "A live child process and the process group RUN-PROGRAM gave it.

The managed range is the group, so termination and
SUBPROCESS-HANDLE-WAIT-FOR-EXIT both observe every member the kernel still
reports, which is why a survivor outlives the command's own settlement.  There is
no stronger containment here: a descendant that leaves the group is not observed
by anything, exactly as the original's fallback documents.

SUBPROCESS-HANDLE-DONE answers once the command has settled and the collected
streams have ended, or once the grace has passed with them still open."))

(defun %handle-grace-seconds (handle)
  (/ (local-subprocess-handle-grace-ms handle) 1000))

(defun %publish-outcome (handle outcome)
  "Record OUTCOME and wake every caller waiting on HANDLE's `done'."
  (eikonal.harness.threads:with-mutex ((%handle-lock handle))
    (unless (%handle-settled-p handle)
      (setf (%handle-outcome handle) outcome
            (%handle-settled-p handle) t)
      (eikonal.harness.threads:condition-broadcast (%handle-done-queue handle)))))

(defun %drain-collected-output (handle)
  "Wait for HANDLE's collected readers to end, bounded by the grace, then stop them.

A survivor holding a collected pipe open is what the bound is for: the stream
cannot end while it lives, and the alternative is a `done' that never answers."
  (let* ((readers (local-subprocess-handle-readers handle))
         (deadline (+ (get-internal-real-time)
                      (* (%handle-grace-seconds handle)
                         internal-time-units-per-second))))
    (loop while (and (some (lambda (reader) (not (%reader-eof-p reader))) readers)
                     (< (get-internal-real-time) deadline))
          do (sleep +read-poll-seconds+))
    (dolist (reader readers)
      (%stop-collect-reader reader))))

(defun %start-direct-waiter (handle)
  "Start the thread that settles HANDLE when its command exits."
  (eikonal.harness.threads:make-thread
   (lambda ()
     (sb-ext:process-wait (local-subprocess-handle-process handle))
     (let ((outcome (%outcome (local-subprocess-handle-process handle))))
       ;; Draining reads pipes a hostile child can break; the settlement must
       ;; still publish, or every waiter on this handle's `done' waits forever.
       (unwind-protect (%drain-collected-output handle)
         (%publish-outcome handle outcome))))
   :name "subprocess direct waiter"))

(defun %observe-range-exit (handle)
  "Start, once, the thread that notices HANDLE's managed range being gone.

Answers that thread.  The range is the process group, so this is the point at
which no descendant is left to signal and the abort listener has nothing more to
do."
  (or (%handle-range-observation handle)
      (setf (%handle-range-observation handle)
            (eikonal.harness.threads:make-thread
             (lambda ()
               (loop while (%group-alive-p (local-subprocess-handle-pid handle))
                     do (sleep +tick-seconds+))
               (setf (%handle-range-exit-observed handle) t)
               (let ((unlisten (%handle-abort-listener handle)))
                 (when unlisten
                   (funcall unlisten)
                   (setf (%handle-abort-listener handle) nil))))
             :name "subprocess range observer"))))

(defun %terminate-with-reason (handle)
  "Begin HANDLE's termination ladder unless it has already begun or finished.

TERM goes out at once and a KILL is staged behind the grace, which is the
original's `kill('SIGTERM')' followed by its timer.  The staging thread ends early
when the range is already gone, so a process that exits on TERM is never signalled
twice."
  (when (or (%handle-range-exit-observed handle)
            (%handle-termination-started handle))
    (return-from %terminate-with-reason nil))
  (setf (%handle-termination-started handle) t)
  (%observe-range-exit handle)
  (kill-group (local-subprocess-handle-pid handle) sb-posix:sigterm)
  (eikonal.harness.threads:make-thread
   (lambda ()
     ;; Tick rather than sleep the whole grace: the range observer sets its flag as
     ;; soon as the group is gone, and a process that already exited on TERM must
     ;; not keep this thread (and its reference to the handle) alive for the rest of
     ;; the grace.  The original's `clearTimeout(graceTimer)' is the same effect.
     (let ((deadline (+ (get-internal-real-time)
                        (* (%handle-grace-seconds handle)
                           internal-time-units-per-second))))
       (loop until (or (%handle-range-exit-observed handle)
                       (>= (get-internal-real-time) deadline))
             do (sleep +tick-seconds+))
       (unless (%handle-range-exit-observed handle)
         (kill-group (local-subprocess-handle-pid handle) sb-posix:sigkill))))
   :name "subprocess kill escalation")
  nil)

(defun %terminate-for-host-exit (handle)
  "Force-stop HANDLE's managed range without waiting, for a host that is exiting.

The original's `terminateForHostExit': KILL, no staging, no observation.  A host
that is on its way out cannot wait for anything."
  (unless (%handle-range-exit-observed handle)
    (kill-group (local-subprocess-handle-pid handle) sb-posix:sigkill))
  nil)

;;; ---------------------------------------------------------------------------
;;; The seam members
;;; ---------------------------------------------------------------------------

(defmethod subprocess-handle-done ((handle local-subprocess-handle))
  (eikonal.harness.threads:with-mutex ((%handle-lock handle))
    (loop until (%handle-settled-p handle)
          do (eikonal.harness.threads:condition-wait (%handle-done-queue handle)
                                       (%handle-lock handle)))
    (%handle-outcome handle)))

(defmethod subprocess-handle-terminate ((handle local-subprocess-handle))
  (%terminate-with-reason handle))

(defmethod subprocess-handle-wait-for-exit ((handle local-subprocess-handle)
                                            &optional signal)
  "Wait until HANDLE's managed range is empty, and answer whether it is.

Answers NIL instead when SIGNAL aborted first, which is the seam's reading of the
original's `waitWithAbort'."
  (when (%handle-range-exit-observed handle)
    (return-from subprocess-handle-wait-for-exit t))
  (let ((thread (%observe-range-exit handle))
        (aborted nil)
        (unlisten nil))
    (when signal
      (setf unlisten
            (eikonal.harness.util.timeout:abort-signal-listen
             signal (lambda (reason) (declare (ignore reason)) (setf aborted t)))))
    (unwind-protect
         (loop until (or aborted (not (eikonal.harness.threads:thread-alive-p thread)))
               do (sleep +tick-seconds+))
      ;; Dropped on the way out, as the original's `removeEventListener' is: one
      ;; left behind keeps firing into a flag nobody reads any more.
      (when unlisten (funcall unlisten)))
    (if aborted nil t)))

;;; ---------------------------------------------------------------------------
;;; The launch
;;; ---------------------------------------------------------------------------

(defun %child-pipe-stream (write-fd)
  "The stream handed to the runner as a child's descriptor.

It wraps WRITE-FD, the end the child writes into, and the parent closes it as soon
as the runner has started the child, which is what makes the parent's read end see
end-of-file.
  Note the polarity: what is handed over is the WRITE end, because the runner uses
the stream's descriptor as the child's own descriptor.  Handing over the read end
would give the child a descriptor it cannot write to."
  (sb-sys:make-fd-stream write-fd
                         :output t
                         :element-type '(unsigned-byte 8)
                         :buffering :none
                         :name "subprocess child pipe"))

(defun %parent-pipe-stream (read-fd label)
  "The binary stream a caller reads a `:pipe'-mode stream through."
  (sb-sys:make-fd-stream read-fd
                         :input t
                         :element-type '(unsigned-byte 8)
                         :buffering :full
                         :name (format nil "subprocess ~a pipe" label)))

(defun %make-output-channel (mode label spill-dir)
  "Prepare one output disposition.

Answers a plist with `:argument' — what the runner is handed — and `:retained' —
what the handle keeps.  `:INHERIT' keeps nothing and hands over `t', so the child
writes into the harness's own descriptor; `:PIPE' hands over a child-side stream
and keeps the caller's binary stream; a collect plist hands over a child-side
stream and keeps a reader over the collected descriptor."
  (cond ((eq mode :inherit)
         (list :argument t :retained nil))
        ((eq mode :pipe)
         (multiple-value-bind (read-fd write-fd) (sb-posix:pipe)
           (list :argument (%child-pipe-stream write-fd)
                 :kind :pipe
                 :retained (%parent-pipe-stream read-fd label))))
        ((collect-mode-p mode)
         (multiple-value-bind (read-fd write-fd) (sb-posix:pipe)
           (sb-posix:fcntl read-fd sb-posix:f-setfl sb-posix:o-nonblock)
           (list :argument (%child-pipe-stream write-fd)
                 :kind :collect
                 :retained (make-instance 'output-collector
                                          :max-bytes (collect-max-bytes mode)
                                          :max-spill-bytes (collect-spill-max-bytes mode)
                                          :label label
                                          :spill-dir spill-dir)
                 :fd read-fd)))
        (t (error 'invalid-output-mode-error :mode mode))))

(defun %discard-output-channel (channel)
  "Release everything CHANNEL opened, for a launch that then failed.

On the success path the child-side stream is closed and the retained side is
handed to the handle; a launch that never happened has no handle, so both sides
and the collected descriptor are released here."
  (let ((argument (getf channel :argument))
        (retained (getf channel :retained))
        (fd (getf channel :fd)))
    (when (streamp argument)
      (handler-case (close argument) (error () nil)))
    (when (streamp retained)
      (handler-case (close retained) (error () nil)))
    (when fd
      (handler-case (sb-posix:close fd) (sb-posix:syscall-error () nil))))
  nil)

(defun %launch (spec program env stdout stderr)
  "Run PROGRAM for SPEC with the prepared output dispositions.

The argument list is SPEC's argv without its program, the working directory and the
whole environment travel as SPEC and ENV spell them, and stdin is the runner's own
pipe exactly when the spec asked for one.  Answers the process."
  (let* ((argv (spawn-spec-argv spec))
         (args (loop for index from 1 below (length argv) collect (aref argv index)))
         (stdin (stdio-stdin (spawn-spec-stdio spec))))
    (loop for (name . value) in env
          do (when (or (%nul-p name) (%nul-p value))
               (error 'nul-in-spawn-input-error
                      :field (format nil "options.env['~a']" name))))
    (sb-ext:run-program
     program args
     :search nil
     :wait nil
     :directory (spawn-spec-cwd spec)
     :environment (loop for (name . value) in env
                        collect (format nil "~a=~a" name value))
     :input (if (eq stdin :ignore) nil :stream)
     :output (getf stdout :argument)
     :error (getf stderr :argument))))

(defun spawn-subprocess (spec program internals)
  "Launch PROGRAM from SPEC and answer the live handle.

PROGRAM is the already resolved executable path; see %LAUNCH and this file's
header for why the launch does not search.  INTERNALS is a plist whose
`:spill-dir' member is the collector's spill directory.

Every synchronous refusal of the request is signalled before anything is started;
VALIDATE-SUBPROCESS-SPEC is the caller's to run, as it is upstream's."
  (let* ((stdio (spawn-spec-stdio spec))
         (control (stdio-control stdio))
         (env (%control-environment (child-env (spawn-spec-env spec)) control))
         (spill-dir (prepare-managed-process-binding internals))
         (stdout (%make-output-channel (stdio-stdout stdio) "stdout" spill-dir))
         (stderr (%make-output-channel (stdio-stderr stdio) "stderr" spill-dir))
         (stdin (stdio-stdin stdio))
         ;; A synchronous launch failure (a bad working directory, say) has no
         ;; handle to release the channels it opened, so it releases them here.
         (process (handler-case (%launch spec program env stdout stderr)
                    (error (condition)
                      (%discard-output-channel stdout)
                      (%discard-output-channel stderr)
                      (error condition))))
         ;; A batch payload needs the same pipe a protocol stream does; it is
         ;; written and closed below, while only :PIPE exposes it on the handle.
         (input (when (or (eq stdin :pipe) (consp stdin))
                  (sb-ext:process-input process))))
    ;; The parent's copies of the child-side descriptors go as soon as the child
    ;; has them, or the read ends would never see end-of-file.
    (dolist (channel (list stdout stderr))
      (let ((argument (getf channel :argument)))
        (when (streamp argument) (close argument))))
    (when (and (consp stdin) (eq (car stdin) :data))
      (handler-case (progn (write-string (getf stdin :data) input)
                           (finish-output input)
                           (close input))
        ;; The stdin write is best effort; a command that exits before reading it
        ;; makes it fail, and the outcome rides on the exit and the output.
        (error () nil)))
    (let ((readers (loop for label in '(:stdout :stderr)
                         for channel = (if (eq label :stdout) stdout stderr)
                         when (eq (getf channel :kind) :collect)
                           collect (%start-collect-reader
                                    (getf channel :fd)
                                    (getf channel :retained)))))
      (let ((handle
              (make-instance
               'local-subprocess-handle
               :process process
               :pid (sb-ext:process-pid process)
               :grace-ms (spawn-spec-grace-ms spec)
               :readers readers
               :stdin (when (eq stdin :pipe) input)
               :stdout (when (eq (getf stdout :kind) :pipe)
                         (getf stdout :retained))
               :stderr (when (eq (getf stderr :kind) :pipe)
                         (getf stderr :retained))
               ;; What a caller reads a collected stream through is the collector
               ;; itself; the draining thread is this file's own machinery.
               :collected (loop for label in '(:stdout :stderr)
                                for channel = (if (eq label :stdout) stdout stderr)
                                when (eq (getf channel :kind) :collect)
                                  append (list label (getf channel :retained))))))
        (let ((signal (spawn-spec-signal spec)))
          (when signal
            (setf (%handle-abort-listener handle)
                  (eikonal.harness.util.timeout:abort-signal-listen
                   signal
                   (lambda (reason)
                     (declare (ignore reason))
                     (%terminate-with-reason handle))))))
        (%start-direct-waiter handle)
        handle))))
