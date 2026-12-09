;;;; terminal.lisp --- the local PTY-backed terminal-process primitive
;;;;
;;;; Port of `subprocess/subprocess-local/src/terminal.ts' (the provider half lives
;;;; at the end of that package's `index.ts').  One owned process session on a real
;;;; terminal: text transport, foreground-group inspection and signalling, whole
;;;; session quiescence, and the shell's own lifecycle reporting overlaid on it.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The terminal is a `setsid' child of this port, not a node-pty allocation
;;;;     `requireNodePty().spawn(…)' allocates a pty, forks, and makes the child a
;;;;     session leader with that pty as its controlling terminal.  SBCL's runner
;;;;     can allocate the pty (`:pty t') but not the session: the child keeps this
;;;;     process's session, so an interactive shell reports "no job control in this
;;;;     shell" and no foreground group can be resolved.  The launch therefore goes
;;;;     through util-linux's `setsid -c -w', which calls setsid(2) and then
;;;;     ioctl(0, TIOCSCTTY) — the exact missing half — and then execs the shell.
;;;;     `-w' keeps the wrapper as a child of this process and propagates the
;;;;     shell's exit status, so the process handle still answers the session's
;;;;     outcome.  See %TERMINAL-LAUNCH for what happens without `setsid'.
;;;;   The shell's pid is discovered, because the wrapper forks
;;;;     `setsid' forks when it is already a group leader, which the runner's child
;;;;     always is, so the pid this process owns is the wrapper's and the shell is
;;;;     its child.  The shell is found once by scanning the process table for that
;;;;     child, and everything the original asks of `terminal.pid' — the foreground
;;;;     group, the session's members, the activity integration's pid fence — is
;;;;     asked of the shell instead.
;;;;   The window size is set through TIOCSWINSZ
;;;;     node-pty takes `rows' and `cols' as fork options.  A fresh pty here reports
;;;;     0×0, which a line editor reads as an unusable terminal, so the size the spec
;;;;     asks for is written to the master with an `ioctl'.  Rows first, then
;;;;     columns, which is the order the kernel structure holds them in.
;;;;   The managed range is the session, because nothing else can be enumerated
;;;;     The original binds a Linux user scope when it can and falls back to its own
;;;;     process group; `managedOwner' is that container, and its whole family is not
;;;;     ported (see SPAWN.LISP's header).  What replaces it is the shell's session:
;;;;     every member the kernel reports as sharing the shell's session is adopted
;;;;     and tracked, and teardown signals those members by identity.  A descendant
;;;;     that calls `setsid' itself leaves the session and is not observed, exactly
;;;;     as a descendant that leaves the original's process group is not.
;;;;   A promise is a blocking call, and the output stream is a pipe
;;;;     `output' is a `PassThrough' upstream, with the pty paused when its buffer
;;;;     fills.  A Common Lisp stream cannot be written from a reader thread, so the
;;;;     output is a real pipe: a reader thread drains the master into the pipe's
;;;;     write end and closes it at end-of-file, which is what ends the caller's
;;;;     stream.  Backpressure is the pipe's own: a caller that does not read fills
;;;;     it, and the thread then stops draining the terminal, which is the pause the
;;;;     original performs by hand.
;;;;   An abandoned output stream defers the master's release
;;;;     The original's pty read is event-driven, so nothing of its own can be inside
;;;;     a pty read when teardown closes the pty.  Here the drain is a thread that
;;;;     blocks inside the output pipe's write once the pipe is full, and a caller
;;;;     that stopped draining leaves it there; joining cannot reach it, and closing
;;;;     the master under it would let its next read land on a recycled descriptor.
;;;;     Teardown therefore joins first, and closes the master only when the reader
;;;;     ended.  When it did not, the output pipe's read end is closed (it belongs to
;;;;     the caller that stopped reading, and the shell is gone) and the reader is
;;;;     given a moment to notice; a reader still parked after that keeps the
;;;;     descriptor, which PTY-RELEASE-DEFERRED-P records and the process object
;;;;     releases when it is collected.  Measured on SBCL 2.6.0 with a `seq' whose
;;;;     output filled the pipe: the close releases a writer already blocked in the
;;;;     kernel, so the reader ends and the master is closed then; the deferred arm
;;;;     is the fallback for a reader that stays inside the master anyway.  No
;;;;     automated case reaches either arm: a parked reader means a descendant still
;;;;     writing, and a ladder that sees survivors deliberately leaves the handle for
;;;;     a later retry instead of finishing it (see %TERMINAL-CLEANUP), so the
;;;;     finish path is not entered in that shape.  The arm is a guard, not a path a
;;;;     test can drive from a live terminal.
;;;;   Windows is not ported
;;;;     `stopShellWindows' and the `win32' branches of signal delivery are the
;;;;     platform's console and job objects; this port has one platform.  The
;;;;     `SIGINT'-as-`\x03' path, `taskkill', and the "signals unsupported" refusals
;;;;     are recorded as not ported in LOG.MD's §六.
;;;;   A terminal's cleanup failures are named conditions
;;;;     Every failure here is a `throw new Error(…)' upstream, so the classes are
;;;;     this port's, on the pattern the rest of the module already follows.

(in-package #:eikonal.harness.native.subprocess-local)

;;; ---------------------------------------------------------------------------
;;; The terminal's own ioctls
;;; ---------------------------------------------------------------------------

(sb-alien:define-alien-routine ("ioctl" %ioctl-int) sb-alien:int
  (fd sb-alien:int) (request sb-alien:unsigned-long) (arg (* sb-alien:int)))

(sb-alien:define-alien-routine ("ioctl" %ioctl-sap) sb-alien:int
  (fd sb-alien:int) (request sb-alien:unsigned-long) (arg sb-sys:system-area-pointer))

(defconstant +tiocgwinsz+ #x5413
  "Read the terminal's window size, as `struct winsize' through a descriptor.")

(defconstant +tiocswinsz+ #x5414
  "Write the terminal's window size, and let the kernel notify the foreground job.")

(defun %terminal-window-size (fd)
  "The terminal's (VALUES ROWS COLS) as the kernel currently reports them."
  (let ((size (make-array 4 :element-type '(unsigned-byte 16) :initial-element 0)))
    (sb-sys:with-pinned-objects (size)
      (%ioctl-sap fd +tiocgwinsz+ (sb-sys:vector-sap size)))
    (values (aref size 0) (aref size 1))))

(defun (setf %terminal-window-size) (value fd)
  "Set the terminal's size to (ROWS COLS).

The other two members of `struct winsize' are the pixel dimensions of the display,
which a terminal this port allocates has none of; they stay zero."
  (destructuring-bind (rows cols) value
    (let ((size (make-array 4 :element-type '(unsigned-byte 16) :initial-element 0)))
      (setf (aref size 0) rows
            (aref size 1) cols)
      (sb-sys:with-pinned-objects (size)
        (%ioctl-sap fd +tiocswinsz+ (sb-sys:vector-sap size)))))
  value)

;;; ---------------------------------------------------------------------------
;;; Constants
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +setsid-program+ "setsid"
  :test #'equalp
  :documentation "The program that gives the shell its own session and controlling terminal.")
(defparameter +terminal-chunk-bytes+ (* 64 1024)
  "The largest read the terminal's reader thread makes at a time.")

(alexandria:define-constant +terminal-shell-poll-seconds+ 0.01
  :test #'equalp
  :documentation "How long the shell-pid scan sleeps between attempts.")

(alexandria:define-constant +terminal-shell-attempts+ 300
  :test #'equalp
  :documentation "How many times the shell-pid scan retries before giving up.

The wrapper forks and execs immediately, so the shell exists within a few
milliseconds; the bound is what keeps a launch that never produced one from hanging
the spawn.")

(alexandria:define-constant +terminal-member-poll-seconds+ 0.025
  :test #'equalp
  :documentation "How long a teardown tier sleeps between liveness readings.

The original's `delay(Math.min(25, …))' cadence, without its remaining-time
arithmetic: this port reads the whole process table each round, so the round itself
is not free and a fixed cadence is the honest one.")

;;; ---------------------------------------------------------------------------
;;; The handle
;;; ---------------------------------------------------------------------------

(defclass local-terminal-handle (subprocess-terminal-handle)
  ((process :initarg :process :reader local-terminal-handle-process)
   (pty-fd :initarg :pty-fd :reader %terminal-pty-fd)
   (pty-stream :initarg :pty-stream :reader %terminal-pty-stream)
   (grace-ms :initarg :grace-ms :reader local-terminal-handle-grace-ms)
   (activity :initarg :activity :initform nil :reader %terminal-activity)
   (root-identity :initarg :root-identity :initform nil
                  :reader %terminal-root-identity)
   (tracked :initform nil :accessor %terminal-tracked)
   (output-write-fd :initarg :output-write-fd :reader %terminal-output-write-fd)
   (output-closed :initform nil :accessor %terminal-output-closed-p)
   (reader-thread :initform nil :accessor %terminal-reader-thread)
   (exited :initform nil :accessor %terminal-exited-p)
   (cleanup-complete :initform nil :accessor %terminal-cleanup-complete-p)
   (cleanup-survivors :initform nil :accessor %terminal-cleanup-survivors)
   (pty-release-deferred :initform nil :accessor %terminal-pty-release-deferred-p)
   (quiescent :initform nil :accessor %terminal-quiescent-p)
   (activity-revision :initform 0 :accessor %terminal-activity-revision)
   (activity-key :initform nil :accessor %terminal-activity-key)
   ;; The four lifecycle slots keep the plain handle's readers so %PUBLISH-OUTCOME
   ;; and the wait queue serve both classes; a terminal's `done' is the same
   ;; settlement, of a different process.
   (outcome :initform nil :accessor %handle-outcome)
   (settled-p :initform nil :accessor %handle-settled-p)
   (lock :initform (eikonal.harness.threads:make-mutex :name "local terminal handle")
         :reader %handle-lock)
   (done-queue :initform (eikonal.harness.threads:make-waitqueue :name "local terminal done")
               :reader %handle-done-queue))
  (:documentation
   "A live terminal session and the process session it owns.

PID is the shell's, not the wrapper's: the wrapper exists only to call setsid(2)
and to carry the session's exit status.  Termination observes the whole session —
every member the kernel reports sharing the shell's session — because a foreground
program that outlives its command is exactly what a persistent shell produces."))

(defun %terminal-grace-seconds (handle)
  (/ (local-terminal-handle-grace-ms handle) 1000))

;;; ---------------------------------------------------------------------------
;;; Launching
;;; ---------------------------------------------------------------------------

(defun %terminal-program (runtime program argv env)
  "The program and argument list the PTY launch runs, as (VALUES PROGRAM ARGS).

`setsid -c -w <argv…>' when this execution world has `setsid', and PROGRAM with the
rest of argv otherwise.  Without it the shell still runs and still talks to the
terminal, but the terminal is nobody's controlling terminal: `tpgid' stays zero, so
foreground inspection answers nothing, and an interactive shell reports that it has no
job control.  That is a weaker terminal, not a broken one, and it is reported rather
than silently accepted — TERMINAL-FOREGROUND-ERROR is what a caller that needs the
foreground group then sees."
  (let ((setsid (handler-case
                    (subprocess-resolve-executable runtime +setsid-program+ env)
                  (error () nil))))
    (if setsid
        (values setsid
                (append (list "-c" "-w") (coerce argv 'list)))
        (values program (loop for index from 1 below (length argv)
                              collect (aref argv index))))))

(defun %terminal-shell-pid (wrapper-pid)
  "The child of WRAPPER-PID, which is the shell the wrapper execs.

`setsid' forks when the process it was started as is already a group leader, which
the runner's child always is, so the shell is one level below the process this port
holds.  Answers NIL when no such child appears within the bound."
  (loop repeat +terminal-shell-attempts+
        do (let ((child (find wrapper-pid (process-snapshot-members (inspect-processes))
                              :key #'process-member-ppid)))
             (when child
               (return (process-member-pid child))))
           (sleep +terminal-shell-poll-seconds+)
        finally (return nil)))

(defun %terminal-reader-loop (handle)
  "Drain the terminal's master into HANDLE's output pipe until it ends."
  (let ((buffer (make-array +terminal-chunk-bytes+ :element-type '(unsigned-byte 8)))
        (pty (%terminal-pty-fd handle))
        (out (%terminal-output-write-fd handle)))
    (labels ((finish ()
               (unless (%terminal-output-closed-p handle)
                 (setf (%terminal-output-closed-p handle) t)
                 (handler-case (sb-posix:close out)
                   (sb-posix:syscall-error () nil)))
               nil))
      (loop
        (let ((count (handler-case
                         (sb-sys:with-pinned-objects (buffer)
                           (sb-posix:read pty (sb-sys:vector-sap buffer)
                                          +terminal-chunk-bytes+))
                       (sb-posix:syscall-error (condition)
                         (if (eql (sb-posix:syscall-errno condition) sb-posix:eagain)
                             :again
                             ;; A terminal whose slave side is gone answers EIO
                             ;; rather than end-of-file; both mean the same thing to
                             ;; a reader that owns the master.
                             (return (finish)))))))
          (cond ((eq count :again) (sleep +read-poll-seconds+))
                ((zerop count) (return (finish)))
                (t (%terminal-write-octets out buffer count))))))))

(defun %terminal-write-octets (fd buffer count)
  "Write BUFFER's first COUNT octets to FD, retrying a full pipe.

The caller's stream is what fills the pipe, so a short write is the caller having
stopped reading: waiting here is the terminal's backpressure, the same pause the
original performs by hand when its PassThrough reports a full buffer."
  (let ((offset 0))
    (loop while (< offset count)
          do (let ((written (handler-case
                                (sb-sys:with-pinned-objects (buffer)
                                  (sb-posix:write fd
                                                  (sb-sys:sap+ (sb-sys:vector-sap buffer)
                                                               offset)
                                                  (- count offset)))
                              (sb-posix:syscall-error (condition)
                                (if (eql (sb-posix:syscall-errno condition)
                                         sb-posix:eagain)
                                    :again
                                    (return-from %terminal-write-octets nil))))))
               (if (eq written :again)
                   (sleep +read-poll-seconds+)
                   (incf offset written))))))

(defun %terminal-exit-thread (handle runtime shell-activity-p)
  "Settle HANDLE when its wrapper exits, then release or retain it.

The wrapper waits for the shell (`setsid -w'), so its exit is the session's.  The
original's `release' runs here: a terminal launched without the activity integration
is torn down as soon as it ends, and one that asked for the integration is left to
the registry that owns it, because that integration exists precisely so the shell may
outlive one command."
  (lambda ()
    (sb-ext:process-wait (local-terminal-handle-process handle))
    (setf (%terminal-exited-p handle) t)
    (%publish-outcome handle (%outcome (local-terminal-handle-process handle)))
    (handler-case
        (if shell-activity-p
            nil
            (%terminal-cleanup handle))
      (error () nil))
    (%forget-live runtime handle)))

(defun spawn-terminal (runtime spec program)
  "Launch PROGRAM for SPEC on a terminal and answer the live handle.

PROGRAM is the already resolved shell executable; the environment, the working
directory, the window size, and the shell's own activity integration travel as SPEC
spells them."
  (let* ((argv (spawn-terminal-spec-argv spec))
         ;; TERM is replaced, not appended: the original spreads the environment
         ;; and then sets `TERM', and an environment holding both spellings leaves a
         ;; C `getenv' reading the first (stale) one.
         (env (append (remove "TERM" (child-env (spawn-terminal-spec-env spec))
                              :key #'car :test #'string=)
                      (list (cons "TERM" (spawn-terminal-spec-terminal-type spec)))))
         (activity (prepare-shell-activity spec env))
         (launch-argv (if activity (shell-activity-argv activity) argv))
         (launch-env (if activity (shell-activity-env activity) env))
         (shell-activity-p (eql (spawn-terminal-spec-shell-activity spec) t)))
    (multiple-value-bind (launch-program args)
        (%terminal-program runtime program launch-argv launch-env)
      (handler-case
          (let ((process (sb-ext:run-program
                          launch-program args
                          :search nil
                          :wait nil
                          :pty t
                          :directory (spawn-terminal-spec-cwd spec)
                          :environment (loop for (name . value) in launch-env
                                             collect (format nil "~a=~a" name value)))))
            (%terminal-publish runtime spec process activity shell-activity-p))
        (error (condition)
          (when activity (shell-activity-dispose activity))
          (error condition))))))

(defun %terminal-publish (runtime spec process activity shell-activity-p)
  "Turn a started PROCESS into the published handle, or clean up a failed launch."
  (let ((stream (sb-ext:process-pty process)))
    (handler-case
        (let* ((pty-fd (sb-sys:fd-stream-fd stream))
               (wrapper-pid (sb-ext:process-pid process))
               (shell-pid (%terminal-shell-pid wrapper-pid))
               (pid (or shell-pid wrapper-pid))
               (root (and shell-pid
                          (process-member-identity
                           (snapshot-member (inspect-processes) shell-pid)))))
          ;; A fresh pty reports 0×0, which a line editor reads as a terminal with
          ;; no room to draw in; the two defaults are node-pty's own.
          (setf (%terminal-window-size pty-fd)
                (list (or (spawn-terminal-spec-rows spec) 30)
                      (or (spawn-terminal-spec-cols spec) 80)))
          (multiple-value-bind (read-fd write-fd) (sb-posix:pipe)
            (let ((handle (make-instance
                           'local-terminal-handle
                           :process process
                           :pid pid
                           :pty-fd pty-fd
                           :pty-stream stream
                           :grace-ms (spawn-terminal-spec-grace-ms spec)
                           :activity activity
                           :root-identity root
                           :output-write-fd write-fd
                           :output (%parent-pipe-stream read-fd "terminal"))))
              (%add-live runtime handle)
              (setf (%terminal-reader-thread handle)
                    (eikonal.harness.threads:make-thread (lambda () (%terminal-reader-loop handle))
                                           :name "terminal pty reader"))
              (eikonal.harness.threads:make-thread
               (%terminal-exit-thread handle runtime shell-activity-p)
               :name "terminal exit watcher")
              handle)))
      (error (condition)
        (%terminal-abandon process activity)
        (error condition)))))

(defun %terminal-abandon (process activity)
  "Force-stop a terminal whose publication failed, and dispose its integration.

Only what the launch already handed over can be stopped: the wrapper is signalled as
its own group, and the shell it forked is reached through the session it leads once it
is in the process table.  A shell that had not appeared yet cannot be addressed at
all, which is why the wrapper is killed last — its exit ends the only handle on
whatever it started."
  (let* ((wrapper-pid (sb-ext:process-pid process))
         (shell-pid (%terminal-shell-pid wrapper-pid))
         (session (and shell-pid
                       (snapshot-session (inspect-processes) shell-pid))))
    (dolist (member session)
      (unless (eql (process-member-pid member) wrapper-pid)
        (signal-member member :sigkill)))
    (when shell-pid
      (signal-process-group shell-pid :sigkill))
    (handler-case (progn (sb-ext:process-kill process sb-posix:sigkill)
                         (sb-ext:process-wait process))
      (error () nil))
    (when activity (shell-activity-dispose activity))
    ;; The master pty outlives the failed publication unless it is closed here.
    (handler-case (%terminal-close-pty-stream (sb-ext:process-pty process))
      (error () nil))
    nil))

;;; ---------------------------------------------------------------------------
;;; The seam members
;;; ---------------------------------------------------------------------------

(defmethod subprocess-terminal-done ((handle local-terminal-handle))
  (eikonal.harness.threads:with-mutex ((%handle-lock handle))
    (loop until (%handle-settled-p handle)
          do (eikonal.harness.threads:condition-wait (%handle-done-queue handle)
                                       (%handle-lock handle)))
    (%handle-outcome handle)))

(defmethod subprocess-terminal-write ((handle local-terminal-handle) data)
  "Write DATA to the terminal's input, with no implicit newline conversion.

The octets go to the master descriptor, not through SBCL's own `process-pty' stream:
that stream accepts a write and delivers nothing — measured on this host, where the
same octets written to the descriptor arrive at the shell at once — so the encoding
is done here instead, and %TERMINAL-WRITE-OCTETS is what waits when the terminal's
input queue is full."
  (when (%terminal-exited-p handle)
    (error 'terminal-exited-error))
  (when (%terminal-activity handle)
    (shell-activity-invalidate (%terminal-activity handle)))
  (let ((octets (sb-ext:string-to-octets data :external-format :utf-8)))
    (%terminal-write-octets (%terminal-pty-fd handle) octets (length octets)))
  nil)

(defmethod subprocess-terminal-resize ((handle local-terminal-handle) cols rows)
  (when (%terminal-exited-p handle)
    (error 'terminal-exited-error))
  (setf (%terminal-window-size (%terminal-pty-fd handle)) (list rows cols))
  nil)

(defmethod subprocess-terminal-inspect-foreground ((handle local-terminal-handle))
  "Inspect the terminal's current foreground process group.

Answers `(:PROCESS-GROUP-ID N :INPUT-WAITING BOOLEAN)', or NIL when the terminal has
no foreground group — which includes a launch that could not be given a controlling
terminal at all."
  (let* ((snapshot (inspect-processes))
         (pid (subprocess-terminal-pid handle)))
    (%terminal-descendants handle snapshot)
    (let ((pgid (snapshot-foreground-pgid snapshot pid)))
      (when pgid
        (let ((member (snapshot-member snapshot pid)))
          (list :process-group-id pgid
                :input-waiting (and member
                                    (snapshot-input-waiting-p
                                     snapshot pgid (process-member-tty-nr member)))))))))

(defmethod subprocess-terminal-signal-foreground ((handle local-terminal-handle)
                                                  signal)
  "Deliver SIGNAL to HANDLE's foreground process group, and answer that group.

SIGKILL aimed at the shell itself is refused: a caller that wants the shell gone is
asking for the session to be terminated, and a SIGKILL would leave the handle
waiting for an exit the wrapper can still report but nothing can re-establish."
  (when (%terminal-activity handle)
    (shell-activity-invalidate (%terminal-activity handle)))
  (let ((foreground (subprocess-terminal-inspect-foreground handle)))
    (unless foreground
      (error 'terminal-foreground-error :pid (subprocess-terminal-pid handle)))
    (let ((pgid (getf foreground :process-group-id)))
      (when (and (eq signal :sigkill) (eql pgid (subprocess-terminal-pid handle)))
        (error 'terminal-kill-shell-error))
      (signal-process-group pgid signal)
      pgid)))

(defmethod subprocess-terminal-inspect-activity ((handle local-terminal-handle))
  "Observe command activity on HANDLE, without interpreting its output.

The shell's own report authorizes `idle' only while a prompt is the last thing that
happened and the foreground group is the shell itself; every other reading is `busy'
or `unknown'.  See SHELL-ACTIVITY.LISP, whose `invalidate' is what keeps input that
has not produced output yet from reading as a quiet prompt."
  (let ((state (if (%terminal-quiescent-p handle) :idle :unknown))
        (revision 0))
    (unless (%terminal-quiescent-p handle)
      (handler-case
          (let* ((shell (if (%terminal-activity handle)
                            (shell-activity-inspect (%terminal-activity handle)
                                                    (subprocess-terminal-pid handle))
                            (list :state :unknown :revision 0)))
                 (snapshot (inspect-processes))
                 (pid (subprocess-terminal-pid handle))
                 (descendants (%terminal-descendants handle snapshot))
                 (root (snapshot-member snapshot pid)))
            (setf revision (getf shell :revision))
            (cond ((plusp (length descendants)) (setf state :busy))
                  ((and (%terminal-exited-p handle)
                        (process-snapshot-complete snapshot)
                        (null root))
                   ;; The shell is gone and its pid is not in the table at all: the
                   ;; session is idle exactly when nothing of it is still alive.
                   (setf state (if (some #'member-alive-p (snapshot-session snapshot pid))
                                   :busy
                                   :idle)))
                  ((and (process-snapshot-complete snapshot)
                        root
                        (equal (process-member-identity root)
                               (%terminal-root-identity handle)))
                   (let ((foreground (snapshot-foreground-pgid snapshot pid)))
                     (setf state (cond ((null foreground) :unknown)
                                       ((eql foreground pid) (getf shell :state))
                                       (t :busy)))))))
        (error () (setf state :unknown))))
    (let ((key (format nil "~d:~a" revision state)))
      (unless (equal key (%terminal-activity-key handle))
        (setf (%terminal-activity-key handle) key)
        (incf (%terminal-activity-revision handle))))
    (list :state state :revision (%terminal-activity-revision handle))))

(defmethod subprocess-terminal-terminate ((handle local-terminal-handle))
  "Terminate every member of HANDLE's session that can still be observed.

Idempotent: the first call runs the ladder and a later one answers at once.  The
order is the original's — descendants first, so a foreground program that traps TERM
cannot hold the shell's exit open, then the shell, then the session once more.  A
terminal whose session would not empty signals TERMINAL-CLEANUP-ERROR, which is what
the original's rejected `terminate()' promise carries."
  (%terminal-cleanup handle)
  (%terminal-report-survivors handle)
  nil)

(defun %terminal-report-survivors (handle)
  "Signal HANDLE's recorded cleanup failure, if the ladder left one."
  (let ((survivors (%terminal-cleanup-survivors handle)))
    (when survivors
      (error 'terminal-cleanup-error
             :pids (mapcar #'process-member-pid survivors)))))

(defun %terminal-cleanup (handle)
  "Run HANDLE's termination ladder once, and record what it could not stop.

The ladder is run by whichever member asks first and the answer is kept, because the
service's disposal asks in two phases — every handle is told to begin, and only then is
each joined — and a second run would read a process table the first one already acted
on.  A ladder that still sees survivors leaves the handle unterminated, which is what
the original's cleared `cleanup' field amounts to: a later call retries."
  (when (%terminal-cleanup-complete-p handle)
    (return-from %terminal-cleanup nil))
  (let ((survivors (%terminal-stop-descendants handle)))
    (unless survivors
      (%terminal-stop-shell handle)
      (setf survivors (%terminal-stop-descendants handle)))
    (setf (%terminal-cleanup-survivors handle) survivors)
    (when (null survivors)
      (%terminal-finish-cleanup handle)))
  nil)

(defun %terminal-close-pty-stream (stream)
  "Close STREAM, which owns the master pty descriptor.

This port reads and writes the master through its descriptor rather than through
SBCL's `process-pty' stream, so nothing else ever closes that stream; left open
it holds a descriptor until the process object is collected."
  (when (and stream (open-stream-p stream))
    (handler-case (close stream) (error () nil)))
  nil)

(defun %terminal-finish-cleanup (handle)
  "Mark HANDLE quiescent, release its master pty, and dispose its integration."
  (setf (%terminal-quiescent-p handle) t
        (%terminal-cleanup-complete-p handle) t)
  ;; Stop the reader before closing what it reads: the shell is already gone, so in
  ;; the ordinary case the reader sees end-of-file and ends on its own, and only then
  ;; is the descriptor safe to release.
  (let* ((reader (%terminal-reader-thread handle))
         (stopped (if (null reader)
                      t
                      (not (eq :timed-out
                               (eikonal.harness.threads:join-thread reader :timeout 5
                                                      :default :timed-out))))))
    (unless stopped
      ;; The reader is not reading the master at all: it is inside the blocking write
      ;; that fills the output pipe, which is what a caller that stopped draining
      ;; leaves behind, and no flag it could set would be seen from there.  Closing
      ;; the pipe's read end makes that write fail, so the reader finishes.  Nothing
      ;; is lost, because the end being closed belongs to exactly the caller that
      ;; stopped reading, and the shell is gone.
      (handler-case (progn (let ((output (subprocess-terminal-output handle)))
         (when output (close output))))
        (error (condition)
          (declare (ignore condition))
          nil))
      (setf stopped (not (eq :timed-out
                             (eikonal.harness.threads:join-thread reader :timeout 1
                                                    :default :timed-out)))))
    (if stopped
        (%terminal-close-pty-stream (%terminal-pty-stream handle))
        ;; Still inside the master after its writer was released: closing the
        ;; descriptor now would let the reader's next read land on a recycled fd
        ;; number, so the release is deferred to the process object's collection
        ;; instead of trading a use-after-close for a descriptor.
        (setf (%terminal-pty-release-deferred-p handle) t)))
  (when (%terminal-activity handle)
    (shell-activity-dispose (%terminal-activity handle)))
  nil)

(defmethod %start-termination ((handle local-terminal-handle))
  "Run HANDLE's ladder, leaving any failure for the join phase to report."
  (%terminal-cleanup handle)
  nil)

(defmethod %join-handle ((handle local-terminal-handle))
  "Wait for HANDLE's wrapper to be reaped, then report what the ladder found."
  (sb-ext:process-wait (local-terminal-handle-process handle))
  (subprocess-terminal-done handle)
  (%terminal-cleanup handle)
  (%terminal-report-survivors handle)
  nil)

(defmethod %force-stop-handle ((handle local-terminal-handle))
  "Force-stop HANDLE's session without waiting, for a host that is exiting.

The original's `terminateForHostExit': KILL, no staging, no observation, and no
identity fence it cannot afford — a host on its way out cannot wait for anything, so
this asks the process table once and signals what it finds."
  (let ((pid (subprocess-terminal-pid handle)))
    (dolist (member (%terminal-adopt handle
                                     (snapshot-session (inspect-processes) pid)))
      (signal-member member :sigkill))
    (signal-process-group pid :sigkill)
    (handler-case (sb-ext:process-kill (local-terminal-handle-process handle)
                                       sb-posix:sigkill)
      (error () nil)))
  nil)

(defun %terminal-stop-descendants (handle)
  "TERM, wait, KILL, wait over HANDLE's adopted session members.

Answers the members that outlived both tiers."
  (let* ((captured (%terminal-descendants handle (inspect-processes))))
    (%terminal-signal-members captured :sigterm)
    ;; The original re-scans after each tier and unions what it finds, so a member
    ;; that trapped TERM and forked during the ladder is adopted — and killed —
    ;; rather than left outside the survivors it reports.
    (let* ((survivors (%terminal-wait-for-members handle captured))
           (members (%terminal-adopt handle (append survivors
                                                    (%terminal-descendants
                                                     handle (inspect-processes))))))
      (%terminal-signal-members members :sigkill)
      (let ((remaining (%terminal-wait-for-members handle members)))
        (remove-if-not #'member-alive-p
                       (%terminal-adopt handle (append remaining
                                                       (%terminal-descendants
                                                        handle (inspect-processes)))))))))

(defun %terminal-stop-shell (handle)
  "TERM the shell, wait for the wrapper, then KILL the shell's group and wait again.

The wrapper is not signalled until its child is gone: it is the process whose exit
settles `done', and killing it first would leave the shell running with nothing left
to wait on it."
  (let ((pid (subprocess-terminal-pid handle)))
    (unless (%terminal-exited-p handle)
      (signal-process-group pid :sigterm)
      (%terminal-wait-for-exit handle))
    (unless (%terminal-exited-p handle)
      (signal-process-group pid :sigkill)
      (%terminal-wait-for-exit handle))
    ;; KILL is the last tier, so a shell still alive here means the terminal could
    ;; not be emptied.  The original reports that as a failed cleanup rather than
    ;; claiming quiescence, and the root pid is deliberately not a tracked
    ;; descendant, so no later survivor scan would catch it.
    (unless (%terminal-exited-p handle)
      (error 'terminal-cleanup-error :pids (list pid)))))

(defun %terminal-wait-for-exit (handle)
  "Wait out HANDLE's grace for its wrapper to settle."
  (let ((deadline (+ (get-internal-real-time)
                     (* (%terminal-grace-seconds handle)
                        internal-time-units-per-second))))
    (loop until (or (%terminal-exited-p handle)
                    (< deadline (get-internal-real-time)))
          do (sleep +terminal-member-poll-seconds+))))

(defun %terminal-wait-for-members (handle members)
  "Wait out HANDLE's grace for MEMBERS to stop being alive."
  (let ((deadline (+ (get-internal-real-time)
                     (* (%terminal-grace-seconds handle)
                        internal-time-units-per-second))))
    (loop for survivors = (remove-if-not #'member-alive-p members)
          while (and survivors (< (get-internal-real-time) deadline))
          do (sleep +terminal-member-poll-seconds+))
    (remove-if-not #'member-alive-p members)))

(defun %terminal-signal-members (members signal)
  "Deliver SIGNAL to every MEMBER, one failure at a time.

An already-exited member is success and never stops the round, which is the
original's own reason for fencing each signal separately."
  (dolist (member members)
    (signal-member member signal))
  nil)

(defun %terminal-descendants (handle snapshot)
  "Adopt and answer the session members HANDLE still observes.

A new member is adopted only while the pid still carries the start identity the
launch captured: after the shell dies, a recycled pid's session must not donate an
unrelated process's children to this terminal's teardown.  Adopted members keep their
own identities, which every signal rechecks."
  (let* ((pid (subprocess-terminal-pid handle))
         (root (snapshot-member snapshot pid))
         (verified (and (%terminal-root-identity handle)
                        root
                        (equal (process-member-identity root)
                               (%terminal-root-identity handle))))
         (members (if verified
                      (append (%terminal-tracked handle)
                              (snapshot-tree snapshot pid)
                              (snapshot-session snapshot pid))
                      (%terminal-tracked handle))))
    (setf (%terminal-tracked handle)
          (remove-if-not #'member-alive-p
                         (remove-if (lambda (member)
                                      (eql (process-member-pid member) pid))
                                    (remove-duplicates
                                     members
                                     :key #'process-member-identity
                                     :test #'equal))))
    (%terminal-tracked handle)))

(defun %terminal-adopt (handle members)
  "HANDLE's tracked members together with MEMBERS, deduplicated by identity."
  (remove-duplicates (append (%terminal-tracked handle) members)
                     :key #'process-member-identity
                     :test #'equal))

;;; ---------------------------------------------------------------------------
;;; The service's terminal member
;;; ---------------------------------------------------------------------------

(defmethod subprocess-spawn-terminal ((runtime local-subprocess-runtime) spec)
  "Allocate a real terminal and start one owned process session from SPEC.

The synchronous refusals come first — an argv with no program, and an abort signal
that has already fired — then the program is resolved in this execution world, then
the session is started.  A launch that fails after the terminal was allocated
disposes the shell's integration directory and force-kills the process, so a refused
spawn leaves nothing behind."
  (let ((argv (spawn-terminal-spec-argv spec)))
    (when (or (null argv) (zerop (length argv)) (zerop (length (aref argv 0))))
      (error 'terminal-argv-error))
    (%throw-if-aborted (spawn-terminal-spec-signal spec))
    (let ((program (subprocess-resolve-executable runtime (aref argv 0)
                                                  (spawn-terminal-spec-env spec))))
      (%throw-if-aborted (spawn-terminal-spec-signal spec))
      (spawn-terminal runtime spec program))))
