;;;; inspector.lisp --- the /proc view one terminal handle inspects its world through
;;;;
;;;; Port of the POSIX half of `subprocess/subprocess-local/src/process-inspector.ts'.
;;;; Upstream's file is a platform pair: a Linux inspector that reads `/proc' and a
;;;; Windows inspector that walks job objects and `tasklist' output.  Only the Linux
;;;; half has a counterpart here, because only it is on this port's one platform;
;;;; the Windows members are recorded as not ported in LOG.MD's §六.
;;;;
;;;; The file exists because TERMINAL.LISP needs what the original's
;;;; `LocalTerminalHandle' reads from its inspector: is a pid still the process it
;;;; was, which descendants and session members does it have, which process group is
;;;; in the terminal's foreground, and is that group waiting on terminal input.
;;;; SPAWN.LISP's header records that `process-inspector.ts' had no counterpart in
;;;; the plain-spawn batch; this is where the part a terminal actually uses lands.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   One snapshot is one `/proc' scan, and identity is (PID . STARTTIME)
;;;;     `snapshot()' reads the table once and every question is asked of that
;;;;     reading, which is what the original's snapshot object is.  A member's
;;;;     identity is its pid together with field 22 of `stat', the boot-relative
;;;;     start time: a recycled pid carries a different one, so a stale identity
;;;;     cannot be mistaken for the process it named.  MEMBER-ALIVE-P re-reads the
;;;;     one process, which is the original's `isAlive' beside its snapshot
;;;;     `alive'.
;;;;   `complete' means the scan itself succeeded
;;;;     The original marks a snapshot incomplete when a platform-specific part of
;;;;     it could not be read, and the activity state machine refuses to authorize
;;;;     `idle' on an incomplete reading.  Here a process that disappeared between
;;;;     the directory listing and its own `stat' is simply not a member — that is
;;;;     what a process exiting mid-scan looks like — so `complete' answers whether
;;;;     the directory listing was read at all.
;;;;   The foreground group is `tpgid', and stdin-waiting is an approximation
;;;;     `foregroundPgid(pid)' is field 8 of the shell's own `stat': the kernel's
;;;;     answer to "who owns this terminal now", which is 0 when nothing does.
;;;;     `isStdinWaiting' is the port's weakest piece: the original reads a
;;;;     platform wait-channel report, and what is ported asks whether some member
;;;;     of that group is interrupted-sleeping with its standard input on this same
;;;;     terminal.  A program blocked on a terminal read answers yes, and so does
;;;;     one sleeping on a timer with its input still on the terminal, so the answer
;;;;     is a hint and never a proof.
;;;;   Signals go out by group or by identity
;;;;     `signalGroup' and `signalProcess' are one `kill'.  The group form is what
;;;;     the terminal delivers to, and the identity form rechecks the start time
;;;;     immediately before signalling, which is the fence the original keeps for a
;;;;     pid that may have been recycled.

(in-package #:eikonal.harness.subprocess.subprocess-local)

;;; ---------------------------------------------------------------------------
;;; One process, as one scan read it
;;; ---------------------------------------------------------------------------

(defstruct (process-member
            (:constructor %make-process-member
                (pid identity ppid pgrp session tty-nr tpgid state)))
  "One live process, in the state one `/proc' scan found it.

IDENTITY is `(PID . STARTTIME)'.  TTY-NR is the device of the terminal the process
is attached to, which is what lets a question about one particular terminal be asked
without another read."
  (pid nil :read-only t)
  (identity nil :read-only t)
  (ppid nil :read-only t)
  (pgrp nil :read-only t)
  (session nil :read-only t)
  (tty-nr nil :read-only t)
  (tpgid nil :read-only t)
  (state nil :read-only t))

(defstruct (process-snapshot (:constructor %make-process-snapshot (members complete)))
  "The process table as one scan read it.

MEMBERS is in pid order and COMPLETE says whether the table was read at all; see
this file's header for why a process that exits mid-scan is not an incomplete
reading."
  (members nil :read-only t)
  (complete nil :read-only t))

(defun %read-process-stat (pid)
  "The fields this file reads out of PID's `stat', or NIL when PID is gone.

The command name is parenthesized and may itself hold a closing parenthesis, so the
fields start after the LAST one; that is the same rule `libc' and `ps' follow.  What
follows that parenthesis begins with a space, and UIOP keeps empty fields, so the
remainder is trimmed before it is split — without that the state would be an empty
string and every index below would name its neighbour."
  (let ((text (handler-case (uiop:read-file-string (format nil "/proc/~d/stat" pid))
                (error () nil))))
    (when text
      (let ((close (position #\) text :from-end t)))
        (when close
          (let ((fields (uiop:split-string
                         (string-left-trim '(#\Space #\Tab #\Newline)
                                           (subseq text (1+ close)))
                         :separator " ")))
            ;; state ppid pgrp session tty-nr tpgid … starttime
            (when (and (>= (length fields) 20)
                       (plusp (length (first fields))))
              (list :state (char (first fields) 0)
                    :ppid (parse-integer (nth 1 fields))
                    :pgrp (parse-integer (nth 2 fields))
                    :session (parse-integer (nth 3 fields))
                    :tty-nr (parse-integer (nth 4 fields))
                    :tpgid (parse-integer (nth 5 fields))
                    :starttime (parse-integer (nth 19 fields))))))))))

(defun %process-pids ()
  "Every pid the process table currently lists, in ascending order."
  (let ((pids '()))
    (dolist (path (directory #p"/proc/*/"))
      (let ((name (car (last (pathname-directory path)))))
        (when (and name (plusp (length name)) (every #'digit-char-p name))
          (push (parse-integer name) pids))))
    (sort pids #'<)))

(defun inspect-processes ()
  "Read the process table once and answer the snapshot."
  (handler-case
      (let ((members '()))
        (dolist (pid (%process-pids))
          (let ((fields (%read-process-stat pid)))
            (when fields
              (push (%make-process-member
                     pid (cons pid (getf fields :starttime))
                     (getf fields :ppid) (getf fields :pgrp) (getf fields :session)
                     (getf fields :tty-nr) (getf fields :tpgid) (getf fields :state))
                    members))))
        (%make-process-snapshot (nreverse members) t))
    ;; A process table that cannot be listed at all is the original's incomplete
    ;; snapshot: nothing may be concluded from an empty answer.
    (error () (%make-process-snapshot '() nil))))

(defun snapshot-member (snapshot pid)
  "The member of SNAPSHOT named PID, or NIL."
  (find pid (process-snapshot-members snapshot) :key #'process-member-pid))

(defun snapshot-tree (snapshot root-pid)
  "ROOT-PID and every descendant of it SNAPSHOT holds.

The walk is over parent links, so a descendant whose parent already exited is not
found; the original's own tree has the same hole, which is why its activity
machine also consults the session."
  (let ((members (process-snapshot-members snapshot)))
    (loop with found = (let ((root (find root-pid members :key #'process-member-pid)))
                         (if root (list root) '()))
          with frontier = (mapcar #'process-member-pid found)
          while frontier
          for children = (remove-if-not (lambda (member)
                                          (member (process-member-ppid member) frontier))
                                        members)
          do (setf frontier (mapcar #'process-member-pid children)
                   found (nconc found children))
          finally (return found))))

(defun snapshot-session (snapshot pid)
  "Every member of SNAPSHOT's session that PID belongs to."
  (let ((member (snapshot-member snapshot pid)))
    (if member
        (remove-if-not (lambda (candidate)
                         (eql (process-member-session candidate)
                              (process-member-session member)))
                       (process-snapshot-members snapshot))
        '())))

(defun member-alive-p (member)
  "Whether MEMBER's exact process is still running.

The pid alone is not the answer: a recycled pid carries a later start time, and
that is the difference between this process and its successor."
  (let ((fields (%read-process-stat (process-member-pid member))))
    (and fields (eql (getf fields :starttime) (cdr (process-member-identity member))))))

(defun snapshot-live-p (snapshot member)
  "Whether MEMBER is still one of SNAPSHOT's members, compared by identity."
  (let ((found (snapshot-member snapshot (process-member-pid member))))
    (and found (equal (process-member-identity found)
                      (process-member-identity member)))))

(defun snapshot-foreground-pgid (snapshot pid)
  "The process group SNAPSHOT shows in PID's terminal foreground, or NIL.

NIL is the kernel's 0 as well as an absent pid: a terminal with no foreground group
and a pid no longer in the table both mean the same thing to a caller, and the
original's `undefined' is that same collapse."
  (let ((member (snapshot-member snapshot pid)))
    (when member
      (let ((tpgid (process-member-tpgid member)))
        (and (plusp tpgid) tpgid)))))

(defun snapshot-input-waiting-p (snapshot pgid tty-nr)
  "Whether some member of PGID looks like it is waiting on TTY-NR for input.

See this file's header: the original asks the platform for a wait channel and this
port asks for an interrupted sleep, with a terminal as standard input, on the
terminal in question, so a yes is a hint and a no is not a proof."
  (some (lambda (member)
          (and (eql (process-member-pgrp member) pgid)
               (eql (process-member-tty-nr member) tty-nr)
               (char= (process-member-state member) #\S)
               (%stdin-on-a-terminal-p member)))
        (process-snapshot-members snapshot)))

(defun %stdin-on-a-terminal-p (member)
  "Whether MEMBER's descriptor zero is a character device.

The member's own `stat' already says this terminal is its controlling terminal, so
the descriptor is read only to tell a program reading the terminal apart from one
that holds it on another descriptor and sleeps for a reason of its own.  The device
number is deliberately not compared: the two encodings of it (`stat''s and the
kernel's `tty_nr') are not the same width, and a character device reached through
the process's own controlling terminal is the fact being asked about."
  (let ((target (handler-case
                    (sb-posix:stat (format nil "/proc/~d/fd/0"
                                           (process-member-pid member)))
                  (error () nil))))
    (and target (sb-posix:s-ischr (sb-posix:stat-mode target)))))

;;; ---------------------------------------------------------------------------
;;; Signalling
;;; ---------------------------------------------------------------------------

(defun signal-number (signal)
  "SIGNAL as a number, for a `kill' this file passes through a variable.

`kill-group' can write `sb-posix:sigterm' literally, because sb-posix resolves a
signal written at a call site to its number.  A signal that arrives as an argument
is already a keyword by the time the alien call sees it, and the platform wants the
number, so the module's own five-member table is what does the translation."
  (or (car (rassoc signal +signal-keywords+))
      (error 'unknown-terminal-signal-error :signal signal)))

(defun signal-process-group (pgid signal)
  "Deliver SIGNAL to the process group PGID.

A non-positive group is refused rather than passed through: `kill(0, …)' addresses
the CALLER's own group, which would turn a failed lookup into the harness
signalling itself."
  (when (plusp pgid)
    (sb-posix:kill (- pgid) (signal-number signal)))
  nil)

(defun signal-member (member signal)
  "Deliver SIGNAL to MEMBER by pid, once its identity still holds.

Answers T when the signal was delivered.  A process that exited in the meantime is
not an error — the caller is trying to remove it and it is already gone — so a
failed identity recheck answers NIL rather than signalling."
  (when (member-alive-p member)
    (handler-case (progn (sb-posix:kill (process-member-pid member)
                                        (signal-number signal))
                         t)
      (sb-posix:syscall-error () nil))))
