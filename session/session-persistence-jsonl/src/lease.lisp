;;;; lease.lisp --- cross-process write ownership for one session's directory
;;;;
;;;; Port of packages/session/session-persistence-jsonl/src/lease.ts.
;;;;
;;;; One exclusive write lock per session directory, held for the whole life of a
;;;; write handle.  The lock is acquired at a write-open of an existing artifact
;;;; and, for a created session, only right before its first materializing write —
;;;; an unmaterialized session has no filesystem footprint.  Readers never touch
;;;; the lock.  Contention maps to the seam's SESSION-ALREADY-OWNED-ERROR.
;;;;
;;;; Differences from the original:
;;;;
;;;;   An `O_EXCL' lock file replaces the kernel `flock(2)' advisory lock
;;;;     Upstream takes a non-blocking `flock(2)' on `session.lock' through a
;;;;     native addon (POSIX) or a named kernel semaphore (Windows).  This port
;;;;     has no such addon, so exclusion is by an exclusive create:
;;;;     `sb-posix:open' with `O_CREAT|O_EXCL' at mode #o600.  An existing file is
;;;;     the seam's SESSION-ALREADY-OWNED-ERROR, and any other errno is
;;;;     re-signalled unchanged.
;;;;   Release removes the lock file, by the same owner only
;;;;     A kernel lock is released by closing its descriptor and the upstream lock
;;;;     file deliberately survives; an `O_EXCL' lock cannot be re-acquired while
;;;;     its file exists, so RELEASE unlinks it.  To avoid a released holder
;;;;     unlinking a successor's lock, the file records the holder's token and
;;;;     RELEASE removes it only while that token still matches — a best-effort
;;;;     check, not an exclusive one: the read and the unlink are two syscalls, so a
;;;;     holder whose file was deleted and recreated between them removes the
;;;;     successor's lock.  Closing that window needs either a kernel lock (which
;;;;     this substitution exists because it lacks) or a deletion by descriptor;
;;;;     the exposure is the same manual-deletion escape hatch the next bullet
;;;;     documents.  Both operations are idempotent.
;;;;   A stale file can outlive a crash, and its successor reclaims it
;;;;     A holder that dies without running close leaves `session.lock' behind.
;;;;     The file records its holder's host and pid, so SESSION-WRITE-LEASE-ACQUIRE
;;;;     asks the kernel whether that pid still exists (signal 0) and removes the
;;;;     file when it does not: a crash costs the next write-open one syscall, not
;;;;     the session.  That recovers, from the token, the property a kernel lock
;;;;     would have given for free on the holder's exit.  Without it a single
;;;;     abnormal exit poisons the conversation permanently — the model log is
;;;;     intact and every later resume is refused — which is how this bit its first
;;;;     user.  A pid is only meaningful on its own host: a token naming another
;;;;     host is never reclaimed, because a shared/NFS session directory would
;;;;     otherwise let one host truncate another's committed events.  Tokens
;;;;     written before the host field existed are judged as this host's, the
;;;;     behaviour they had when they were written.
;;;;   Nothing else is expropriated
;;;;     A live holder — in this process, in another process, or one that answers
;;;;     EPERM — still yields SESSION-ALREADY-OWNED-ERROR, so upstream's refusal to
;;;;     evict a wedged writer stands, and deleting the lock file remains the
;;;;     documented escape hatch.  A file with no readable pid (a holder caught
;;;;     between the create and the token write) is left alone until it is older
;;;;     than +ORPHAN-LOCK-GRACE-SECONDS+.
;;;;   The inode-verification retry is gone
;;;;     It existed because a POSIX lock names an inode, not a path, and an
;;;;     unlinked-and-recreated lock file could be locked on an orphaned inode.  An
;;;;     `O_EXCL' create names the path directly, so the churn case cannot arise.
;;;;   `win32.ts' is not ported
;;;;     There is no Windows branch; the kernel semaphore and its release are gone
;;;;     with the platform.

(in-package #:eikonal.harness.session.session-persistence-jsonl)

(alexandria:define-constant +lease-filename+ "session.lock"
  :test #'equalp
  :documentation "Base name of the exclusive lock file inside a session's directory.")

;;; ---------------------------------------------------------------------------
;;; Private filesystem helpers
;;; ---------------------------------------------------------------------------

(defun %mkdir (path mode)
  "Create the one directory PATH at MODE, or answer quietly when it exists."
  (handler-case (sb-posix:mkdir path mode)
    (sb-posix:syscall-error (condition)
      (unless (= (sb-posix:syscall-errno condition) sb-posix:eexist)
        (error condition)))))

(defun ensure-directory-tree (path mode)
  "Create PATH and its missing ancestors, each at permission bits MODE.

PATH is a plain path string; a component that already exists keeps its own mode,
which is what a recursive `mkdir' does."
  (let* ((trimmed (%strip-trailing-slashes path))
         (absolute (and (plusp (length trimmed)) (char= (char trimmed 0) #\/))))
    (loop with start = (if absolute 1 0)
          for slash = (position #\/ trimmed :start start)
          for end = (or slash (length trimmed))
          for prefix = (subseq trimmed 0 end)
          do (when (and (plusp (length prefix)) (not (string= prefix "/")))
               (%mkdir prefix mode))
          while slash
          do (setf start (1+ slash))))
  (values))

(defun %write-exclusive (path token)
  "Create PATH exclusively at #o600, write TOKEN, and fsync it before close.

Answers T when the file was created.  The exclusive create is what makes the
lock contentious: EEXIST means another holder owns the path."
  (handler-case
      (let* ((descriptor (sb-posix:open path
                                        (logior sb-posix:o-wronly
                                                sb-posix:o-creat
                                                sb-posix:o-excl)
                                        #o600)))
        (handler-case
            (let ((stream (sb-sys:make-fd-stream descriptor :output t
                                                            :element-type 'character
                                                            :external-format :utf-8
                                                            :name path)))
              (unwind-protect
                   (progn
                     (write-string token stream)
                     (force-output stream)
                     (sb-posix:fsync descriptor))
                (close stream)))
          (error (condition)
            (ignore-errors (sb-posix:close descriptor))
            (ignore-errors (sb-posix:unlink path))
            (error condition)))
        t)
    (sb-posix:syscall-error (condition)
      (if (= (sb-posix:syscall-errno condition) sb-posix:eexist)
          nil
          (error condition)))))

(defun %read-token (path)
  "The token stored in PATH, or NIL when PATH is absent or unreadable."
  (handler-case
      (with-open-file (stream path :direction :input
                                   :element-type 'character
                                   :external-format :utf-8)
        (let ((out (make-string-output-stream)))
          (loop for character = (read-char stream nil :eof)
                until (eq character :eof)
                do (write-char character out))
          (get-output-stream-string out)))
    (error () nil)))

(defun %host-name ()
  "This host's name as a lock token spells it.

A slash would make the host field ambiguous with the pid separator, so it is
replaced; the name is otherwise opaque to the protocol."
  (substitute #\_ #\/ (machine-instance)))

(defun %random-token ()
  "A fresh, unguessable token naming one lock holder.

The token is `<host>/<pid>-<random hex>`.  The pid lets a successor tell a lock
held by a live writer from one orphaned by a crash, and the host keeps a pid
meaningful only where it was allocated."
  (with-open-file (stream "/dev/urandom" :element-type '(unsigned-byte 8))
    (let ((bytes (make-array 16 :element-type '(unsigned-byte 8))))
      (read-sequence bytes stream)
      (format nil "~a/~d-~(~{~2,'0x~}~)"
              (%host-name) (sb-posix:getpid) (coerce bytes 'list)))))

(defun %lease-identity (path)
  "PATH's `(DEV . INO)', or NIL when it does not exist."
  (handler-case
      (let ((stat (sb-posix:stat path)))
        (cons (sb-posix:stat-dev stat) (sb-posix:stat-ino stat)))
    (sb-posix:syscall-error () nil)))

;;; ---------------------------------------------------------------------------
;;; Orphaned locks
;;; ---------------------------------------------------------------------------
;;;
;;; A holder that dies without running close leaves its lock file behind, and an
;;; `O_EXCL' lock cannot be taken while that file exists.  The token names the
;;; holder's pid, so the next write-open can ask the kernel whether the holder is
;;; still there and reclaim the file when it is not.

(defparameter *orphan-lock-grace-seconds* 300
  "How long a lock file without a readable holder pid must sit before it is reclaimed.

A deployment setting rather than a constant: the write lease's tests rebind it to
reach the expiry path without waiting five minutes.

A holder creates the file and then writes its token; a file caught between the two
carries no pid yet.  Reclaiming that immediately would hand a live holder's lock to
a second writer, so the sweep waits this long first.  A token that does name a pid
is judged at once: the process is either there or it is not.")

(defun %token-host (token)
  "The host a lock TOKEN names, or NIL for a token written before the host field."
  (when token
    (let ((slash (position #\/ token)))
      (and slash (subseq token 0 slash)))))

(defun %token-pid (token)
  "The pid a lock TOKEN records, or NIL when it carries none.

A pid of zero is not a holder — signal 0 to pid 0 probes the caller's own
process group — so that too answers NIL and falls to the age rule."
  (when token
    (let* ((slash (position #\/ token))
           (start (if slash (1+ slash) 0))
           (end (position-if-not #'digit-char-p token :start start)))
      (when (and end (> end start))
        (let ((pid (parse-integer token :start start :end end)))
          (and (plusp pid) pid))))))

(defun %lock-holder-pid (path)
  "The pid the lock file at PATH records, or NIL when it carries none."
  (%token-pid (%read-token path)))

(defun %pid-live-p (pid)
  "Whether PID still names a process on this host.

Signal 0 asks the kernel without delivering anything.  ESRCH is the only answer
that proves the holder is gone; EPERM says the process exists and belongs to
someone else, which still counts as a live writer."
  (handler-case
      (progn (sb-posix:kill pid 0) t)
    (sb-posix:syscall-error (condition)
      (not (= (sb-posix:syscall-errno condition) sb-posix:esrch)))))

(defun %lock-age-seconds (path)
  "Seconds since PATH was last modified, or NIL when it cannot be statted."
  (handler-case
      (let ((stat (sb-posix:stat path)))
        (- (get-universal-time) (+ 2208988800 (sb-posix:stat-mtime stat))))
    (sb-posix:syscall-error () nil)))

(defun %orphan-lock-p (path)
  "Whether the lock file at PATH provably has no live holder.

A token naming a different host is never an orphan: this process cannot see that
host's process table, and a shared session directory must not let it truncate
another host's committed events.  A token with no host field is pre-host-format
and is judged as local, which is the behaviour it had when written."
  (let ((token (%read-token path)))
    (let ((host (%token-host token)))
      (if (and host (not (string= host (%host-name))))
          nil
          (let ((pid (%token-pid token)))
            (cond
              (pid (not (%pid-live-p pid)))
              (t (let ((age (%lock-age-seconds path)))
                   (and age (> age *orphan-lock-grace-seconds*))))))))))

(defun %reclaim-orphan-lock (path)
  "Remove PATH when it is an orphaned lock; answers T when PATH is gone afterwards.

The file is removed only while it still carries the token that was judged and
still names the same inode — the same best-effort check RELEASE makes — so a
successor that replaced the file in between keeps its own lock."
  (let ((stored (%read-token path))
        (identity (%lease-identity path)))
    (when (and stored identity (%orphan-lock-p path))
      (when (and (equal stored (%read-token path))
                 (equal identity (%lease-identity path)))
        (handler-case (sb-posix:unlink path)
          (sb-posix:syscall-error (condition)
            (unless (= (sb-posix:syscall-errno condition) sb-posix:enoent)
              (error condition)))))))
  (null (%lease-identity path)))

;;; ---------------------------------------------------------------------------
;;; The lease
;;; ---------------------------------------------------------------------------

(defclass session-write-lease ()
  ((path :initarg :path :reader %lease-path)
   (token :initarg :token :reader %lease-token)
   (released :initform nil :accessor %lease-released-p))
  (:documentation
   "One held write lock, constructed only by SESSION-WRITE-LEASE-ACQUIRE.

The lock file records this holder's own token; release removes that file only
while the token still matches."))

(defun session-write-lease-p (object)
  "Whether OBJECT is one held write lock."
  (typep object 'session-write-lease))

(defmethod print-object ((lease session-write-lease) stream)
  (print-unreadable-object (lease stream :type t :identity t)
    (format stream "~a~:[~; released~]" (%lease-path lease) (%lease-released-p lease))))

(defun session-write-lease-acquire (dir id)
  "Acquire the session directory's exclusive write lock.

DIR is the session's artifact directory, created if absent, and ID the session
the lock guards.  Signals the seam's SESSION-ALREADY-OWNED-ERROR while a live
holder keeps the lock; a file left behind by a holder that no longer exists is
reclaimed first (see %ORPHAN-LOCK-P), so one crash does not refuse every later
write-open of the same session."
  (ensure-directory-tree dir #o700)
  (let* ((path (%join-path dir +lease-filename+))
         (token (%random-token)))
    (when (%write-exclusive path token)
      (return-from session-write-lease-acquire
        (make-instance 'session-write-lease :path path :token token)))
    ;; EEXIST: either a live writer, or a lock file a dead one left behind.
    (%reclaim-orphan-lock path)
    (when (%write-exclusive path token)
      (return-from session-write-lease-acquire
        (make-instance 'session-write-lease :path path :token token)))
    (error 'session-already-owned-error :session-id id)))

(defun session-write-lease-release (lease)
  "Release the lock by removing its file while this holder's token still matches.

Idempotent.  A file that no longer carries this holder's token — one removed and
recreated by another process, or already released — is left alone.  The check is
best effort: the read and the unlink are two syscalls, so the file's identity is
compared on both sides of the read to narrow the window in which a successor could
have replaced it (see the file header)."
  (unless (%lease-released-p lease)
    (setf (%lease-released-p lease) t)
    (let* ((path (%lease-path lease))
           (identity (%lease-identity path)))
      (when identity
        (let ((stored (%read-token path)))
          (when (and stored
                     (string= stored (%lease-token lease))
                     ;; Still the same inode the token was read from: one replaced
                     ;; in between belongs to a successor whose lock must survive.
                     (equal identity (%lease-identity path)))
            (handler-case (sb-posix:unlink path)
              (sb-posix:syscall-error (condition)
                (unless (= (sb-posix:syscall-errno condition) sb-posix:enoent)
                  (error condition)))))))))
  (values))
