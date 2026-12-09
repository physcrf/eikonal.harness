;;;; atomic-write.lisp --- atomic file replacement and cross-process writer lock
;;;;
;;;; Port of packages/util/atomic-write/src/index.ts.
;;;;
;;;; WRITE-FILE-ATOMIC replaces a file in one step.  The content goes to a
;;;; random-suffix sibling opened with exclusive create and the caller's
;;;; permission bits, and a rename commits it.  A reader therefore observes
;;;; either the old or the new complete content, and the replacement inode
;;;; carries the stated mode from its first moment rather than being chmodded
;;;; into it afterwards.  The temp file is fsynced before the rename and the
;;;; parent directory after it, so the replacement is on stable storage once
;;;; the call answers.
;;;;
;;;; WITH-FILE-LOCK serializes writers of one file through an exclusively
;;;; created `<file>.lock` sibling, so a read-modify-commit cycle cannot
;;;; resurrect a state another writer just replaced.  Readers stay lock-free,
;;;; because the rename commit is atomic on its own.  A lock left by a holder
;;;; that died is reclaimed from the pid it names; a live holder, or one whose
;;;; token cannot be read and whose file is still young, is left alone.
;;;;
;;;; The kernel calls go through SBCL's POSIX layer.  The standard cannot create
;;;; a file exclusively and state its permission bits in the same call: OPEN with
;;;; :IF-EXISTS NIL gives the exclusivity but takes the umask's mode, and a CHMOD
;;;; afterwards is the race the original avoids.
;;;;
;;;; Two parts of the original are not ported, both describing behaviour this
;;;; platform does not have.  Its Windows rename retry (bounded retries of
;;;; EACCES, EBUSY, and EPERM, with an atomicity probe between them) and its
;;;; Windows lock-contention probe (an unconfirmed EPERM counts as contention
;;;; only when the lock path still exists) exist for a rename that can fail
;;;; against an open handle.  Here a failed rename or lock create is reported as
;;;; the kernel reported it, and only "already exists" is read as contention.

(in-package #:eikonal.harness.util.atomic-write)

(defmacro %cleanup-ignoring-errors (&body body)
  "Run BODY as a cleanup step; a failure must not mask the original condition.

Only the atomic-write rollback and debris-removal paths use this; the policy is
stated once here instead of repeating a bare IGNORE-ERRORS."
  `(handler-case (progn ,@body)
     (error (condition)
       (declare (ignore condition))
       nil)))

;;; ---------------------------------------------------------------------------
;;; Protocol invariants
;;; ---------------------------------------------------------------------------
;;; The retry cadence and the fallback limit are robustness invariants of the
;;; cross-process write protocol rather than deployment settings.  They govern
;;; how often a contender asks, which no caller has a reason to vary.  The limit
;;; is per call, because how long is worth waiting is a property of the operation
;;; the holder runs.

(defconstant +temp-name-bytes+ 6
  "Random bytes in the suffix of a replacement's temp file.")

(defconstant +lock-mode+ #o600
  "Permission bits of a lock file, which names the process holding it.")

(defconstant +default-mode+ #o666
  "Permission bits of a replacement when the caller states none, before the umask.")

(defconstant +lock-retry-initial-seconds+ 0.02
  "How long a contender waits before asking a second time.")

(defconstant +lock-retry-max-seconds+ 0.2
  "Ceiling on the wait between two attempts, so a long wait keeps asking.")

(defconstant +default-lock-wait-seconds+ 2.0
  "How long a contender waits for a holder when the caller states no limit.")

(defconstant +orphan-lock-grace-seconds+ 300
  "How long a lock file with no readable pid is left alone.

The window between the exclusive create and the pid write is nanoseconds, so a
file with no token is either that window or a truncated write.  The grace is
generous because wrongly reclaiming a live lock is worse than waiting: the same
trade the session log's write lease makes.")

;;; ---------------------------------------------------------------------------
;;; Failure
;;; ---------------------------------------------------------------------------

(define-condition file-lock-timeout (error)
  ((path :initarg :path :reader file-lock-timeout-path))
  (:documentation
   "The writer lock of a file stayed held past the caller's limit.

   Expiry fails the contender rather than guessing whether the lock still has an
   owner.  A lock whose pid is gone is reclaimed before the wait; one whose pid
   is unreadable is reclaimed only after the orphan grace, and one whose pid is
   alive is never touched.")
  (:report
   (lambda (condition stream)
     (format stream "timed out waiting for the writer lock at ~a"
             (file-lock-timeout-path condition)))))

;;; ---------------------------------------------------------------------------
;;; Kernel primitives
;;; ---------------------------------------------------------------------------

(defun %random-hex (byte-count)
  "BYTE-COUNT bytes from the kernel, rendered as lowercase hex.

The suffix of a temp file must be unguessable.  Exclusive create already refuses
to follow a symlink planted at the temp path, but a guessable name would let a
contender create the temp first and win that way instead.  /dev/urandom is the
one randomness source that needs no library."
  (with-open-file (stream "/dev/urandom" :element-type '(unsigned-byte 8))
    (let ((buffer (make-array byte-count :element-type '(unsigned-byte 8))))
      (read-sequence buffer stream)
      (format nil "~(~{~2,'0x~}~)" (coerce buffer 'list)))))

(defun %parent-directory (pathname)
  "The directory PATHNAME sits in, as a directory pathname."
  (make-pathname :name nil :type nil :version nil :defaults pathname))

(defun %create-exclusive (pathname mode)
  "An output stream on a freshly created PATHNAME, or NIL when it is already there.

O_EXCL is what makes the create exclusive, so a symlink planted at PATHNAME is
refused rather than followed, and the fresh inode carries MODE from its first
moment.  Only \"already exists\" answers NIL.  Anything else the kernel reports is
a real failure and is resigned, which is how a caller learns that the parent is
not a directory rather than waiting out a lock that was never taken."
  (handler-case
      (sb-sys:make-fd-stream
       (sb-posix:open (namestring pathname)
                      (logior sb-posix:o-wronly sb-posix:o-creat sb-posix:o-excl)
                      mode)
       :output t
       :element-type 'character
       :external-format :utf-8
       :name (namestring pathname))
    (sb-posix:syscall-error (condition)
      (if (= (sb-posix:syscall-errno condition) sb-posix:eexist)
          nil
          (error condition)))))

(defun %fsync-directory (directory)
  "Flush DIRECTORY's entry changes to stable storage."
  (let ((descriptor (sb-posix:open (namestring directory) sb-posix:o-rdonly)))
    (unwind-protect (sb-posix:fsync descriptor)
      (sb-posix:close descriptor))))

(defun %write-temp-file (pathname content mode)
  "Create PATHNAME exclusively at MODE, write CONTENT, and fsync it.

The descriptor is fsynced before the close, so the bytes the rename will publish
are already on the medium when the rename happens."
  (let ((descriptor
          (handler-case
              (sb-posix:open (namestring pathname)
                             (logior sb-posix:o-wronly sb-posix:o-creat sb-posix:o-excl)
                             mode)
            (sb-posix:syscall-error (condition)
              (if (= (sb-posix:syscall-errno condition) sb-posix:eexist)
                  (error 'temp-file-exists-error :path pathname)
                  (error condition)))))
        (stream nil))
    (unwind-protect
         (progn
           (setf stream (sb-sys:make-fd-stream descriptor :output t
                                                          :element-type 'character
                                                          :external-format :utf-8
                                                          :name (namestring pathname)))
           (write-string content stream)
           ;; The stream's buffer must reach the descriptor before the fsync
           ;; covers it.
           (force-output stream)
           (sb-posix:fsync descriptor))
      (if stream
          (close stream)
          (%cleanup-ignoring-errors (sb-posix:close descriptor))))))

(defun ensure-directories (directory mode)
  "Create DIRECTORY and its missing ancestors, each with permission bits MODE.

The standard's ENSURE-DIRECTORIES-EXIST has no say over the mode, and a caller
asking for a private tree needs one: a credential or settings directory left at
the umask's default is readable by every user on the machine.  Components that
already exist keep their own mode, which is what the original's recursive MKDIR
does too, since the kernel ignores the mode of a directory that is already
there.

This is exported because a caller that takes a writer lock before it writes
anything needs the directory to exist first, and the rule for creating one is
the same rule either way.  A second copy of it would be a second place for the
missing-ancestors and existing-component cases to drift."
  (let ((base (first (pathname-directory directory)))
        (accumulated '()))
    (dolist (component (rest (pathname-directory directory)))
      (push component accumulated)
      (handler-case
          (sb-posix:mkdir (namestring (make-pathname
                                       :directory (cons base (reverse accumulated))
                                       :defaults directory))
                          mode)
        (sb-posix:syscall-error (condition)
          (unless (= (sb-posix:syscall-errno condition) sb-posix:eexist)
            (error condition)))))))

(defun ensure-directory-tree (path mode)
  "Create PATH and its missing ancestors, each at permission bits MODE.

PATH is a POSIX path string, which is what the native backends hold.  A
component that already exists keeps its own mode, exactly like `mkdir -p`.
This is the string-level counterpart of ENSURE-DIRECTORIES, for callers whose
filesystem layer works in strings rather than pathnames."
  (let* ((trimmed (string-right-trim "/" path))
         (absolute (and (plusp (length trimmed)) (char= (char trimmed 0) #\/))))
    (loop with start = (if absolute 1 0)
          for slash = (position #\/ trimmed :start start)
          for end = (or slash (length trimmed))
          for prefix = (subseq trimmed 0 end)
          do (when (and (plusp (length prefix)) (not (string= prefix "/")))
               (handler-case (sb-posix:mkdir prefix mode)
                 (sb-posix:syscall-error (condition)
                   (unless (= (sb-posix:syscall-errno condition) sb-posix:eexist)
                     (error condition)))))
          while slash
          do (setf start (1+ slash)))
    (values)))

;;; ---------------------------------------------------------------------------
;;; Replacement
;;; ---------------------------------------------------------------------------

(defun %replace-file (target content mode)
  "Write CONTENT to a fresh sibling of TARGET and rename it over TARGET.

The temp file is a sibling so that the rename stays within one filesystem, which
is what makes it atomic.  A failure at any point leaves TARGET exactly as it
was, and the temp file is removed so a retry cannot trip over it."
  (let ((temp (format nil "~a.~a.tmp" (namestring target) (%random-hex +temp-name-bytes+)))
        (committed nil))
    (unwind-protect
         (progn
           (%write-temp-file temp content mode)
           ;; The rename is the commit.  It replaces a symlinked TARGET itself
           ;; rather than writing through to whatever it points at.
           (sb-posix:rename temp (namestring target))
           ;; The rename's directory entry is not durable until the directory
           ;; itself is fsynced, which is what makes a crash after this call
           ;; answer lose nothing.
           (%fsync-directory (%parent-directory target))
           (setf committed t))
      (unless committed
        (%cleanup-ignoring-errors (delete-file temp))))))

(defun write-file-atomic (filename content &key mode dir-mode)
  "Replace FILENAME with CONTENT in one atomic step, creating parent directories.

FILENAME is a pathname designator and CONTENT a string.  Readers of FILENAME see
either the old or the new complete content, never a partial write, and the file
ends up with exactly MODE.  A symlink at FILENAME is replaced rather than
followed, so a caller writing through a name it does not control cannot be
redirected.

MODE is the permission bits of the replacement.  Omitting it takes the umask's
default, which is what the kernel gives a fresh file.  The original states it as
a required field so that the permission decision stays visible at every call
site; here it is optional, because an omitted argument is what a caller reading
the signature sees anyway.

DIR-MODE is the permission bits of every directory this call creates.  Omitting
it takes the mkdir default, which is right for a tree that holds nothing
private.  State #o700 for a tree that does, such as one holding credentials.

Returns no values."
  (let ((target (pathname filename)))
    (if dir-mode
        (ensure-directories (%parent-directory target) dir-mode)
        (ensure-directories-exist target))
    (%replace-file target content (or mode +default-mode+))
    (values)))

;;; ---------------------------------------------------------------------------
;;; Writer lock
;;; ---------------------------------------------------------------------------

(defun %take-lock-file (pathname)
  "Create the lock file PATHNAME naming this process, or answer NIL.

Answers T when this process now owns the lock.  A NIL answer means the file was
already there, which is contention rather than a failure.  The lock is a fresh
inode at mode 0600, so the pid inside is readable only by the user running the
writer."
  (let ((stream (%create-exclusive pathname +lock-mode+)))
    (when stream
      (unwind-protect
           (format stream "~a~%" (sb-posix:getpid))
        (close stream))
      t)))

(defun %lock-pid (pathname)
  "The pid the lock file PATHNAME names, or NIL when it names none.

A token this reader cannot parse is treated as no token, which is why the
caller's grace exists: a lock caught between its create and its pid write must
not be stolen from a holder that is still running."
  (handler-case
      (with-open-file (stream pathname :direction :input :if-does-not-exist nil)
        (when stream
          (let ((line (read-line stream nil nil)))
            (and line (%cleanup-ignoring-errors (parse-integer line))))))
    (error () nil)))

(defun %lock-holder-alive-p (pid)
  "Whether PID names a process that must be left alone.

Signal 0 asks the kernel without delivering anything: success and EPERM both
mean the pid exists, ESRCH is the only answer that proves it does not.  Any
other failure is treated as alive, because refusing to reclaim is recoverable
and stealing a live lock is not."
  (handler-case (progn (sb-posix:kill pid 0) t)
    (sb-posix:syscall-error (condition)
      (not (= (sb-posix:syscall-errno condition) sb-posix:esrch)))))

(defun %reclaim-stale-lock (pathname)
  "Remove PATHNAME when its holder is provably gone; answer whether it did.

A pid that answers ESRCH is the crash case the exclusive-create protocol
otherwise turns into a permanent wedge.  A file with no readable pid is removed
only after +ORPHAN-LOCK-GRACE-SECONDS+, so the create-to-write window of a live
holder is never stolen."
  (let ((pid (%lock-pid pathname)))
    (cond
      ((and pid (not (%lock-holder-alive-p pid)))
       (%cleanup-ignoring-errors (delete-file pathname))
       t)
      ((null pid)
       (let ((written (%cleanup-ignoring-errors (file-write-date pathname))))
         (when (and written
                    (> (- (get-universal-time) written)
                       +orphan-lock-grace-seconds+))
           (%cleanup-ignoring-errors (delete-file pathname))
           t)))
      (t nil))))

(defun %call-with-file-lock (filename thunk wait-seconds)
  "Call THUNK while holding the writer lock of FILENAME.

The lock is taken before THUNK runs and released after it returns or signals, so
a failed commit still lets the next writer in."
  (let* ((lock (format nil "~a.lock" (namestring (pathname filename))))
         (limit (or wait-seconds +default-lock-wait-seconds+))
         (deadline (+ (get-internal-real-time)
                      (round (* limit internal-time-units-per-second))))
         (delay +lock-retry-initial-seconds+))
    (loop
      (when (%take-lock-file lock)
        (unwind-protect
             (return (funcall thunk))
          ;; Only the owner removes the lock, on both outcomes.  A contender
          ;; never does, because the age of a lock file cannot prove that its
          ;; owner stopped.
          (%cleanup-ignoring-errors (delete-file lock))))
      ;; A lock that provably names a dead holder is reclaimed, so one crash
      ;; does not wedge every later writer.  A live holder, or a young lock with
      ;; no readable token, is left where it is.
      (%reclaim-stale-lock lock)
      (when (>= (get-internal-real-time) deadline)
        (error 'file-lock-timeout :path lock))
      (sleep delay)
      (setf delay (min (* delay 2) +lock-retry-max-seconds+)))))

(defmacro with-file-lock ((filename &key wait-seconds) &body body)
  "Hold the writer lock of FILENAME while BODY runs.

BODY is the read-modify-commit cycle, and the lock is released whether it returns
or signals.  Two writers of one file therefore never interleave, so a commit
built on a read cannot land on top of a state that read never saw.

WAIT-SECONDS bounds how long to wait for a holder that is already there.
Omitting it waits two seconds.  State a larger value when the holder's operation
legitimately runs longer than file work, because a contender that times out
signals FILE-LOCK-TIMEOUT rather than guessing whether the lock still has an
owner.

Returns whatever BODY returns."
  `(%call-with-file-lock ,filename (lambda () ,@body) ,wait-seconds))
