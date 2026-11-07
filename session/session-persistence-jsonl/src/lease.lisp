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
;;;;   A stale file can outlive a crash
;;;;     This is the honest cost of the substitution: a holder that dies without
;;;;     running close leaves `session.lock' behind, and a successor sees
;;;;     SESSION-ALREADY-OWNED-ERROR until the file is removed.  A kernel lock
;;;;     would have been dropped by the kernel on the holder's exit.  There is
;;;;     deliberately no expiry, matching upstream's own refusal to expropriate a
;;;;     wedged writer; the escape hatch is the same documented one — deleting the
;;;;     lock file.
;;;;   The inode-verification retry is gone
;;;;     It existed because a POSIX lock names an inode, not a path, and an
;;;;     unlinked-and-recreated lock file could be locked on an orphaned inode.  An
;;;;     `O_EXCL' create names the path directly, so the churn case cannot arise.
;;;;   `win32.ts' is not ported
;;;;     There is no Windows branch; the kernel semaphore and its release are gone
;;;;     with the platform.

(in-package #:eikonal.harness.session.session-persistence-jsonl)

(defparameter +lease-filename+ "session.lock"
  "Base name of the exclusive lock file inside a session's directory.")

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

(defun %random-token ()
  "A fresh, unguessable token naming one lock holder."
  (with-open-file (stream "/dev/urandom" :element-type '(unsigned-byte 8))
    (let ((bytes (make-array 16 :element-type '(unsigned-byte 8))))
      (read-sequence bytes stream)
      (format nil "~d-~(~{~2,'0x~}~)" (sb-posix:getpid) (coerce bytes 'list)))))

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
the lock guards.  Signals the seam's SESSION-ALREADY-OWNED-ERROR while another
holder keeps the lock."
  (ensure-directory-tree dir #o700)
  (let* ((path (%join-path dir +lease-filename+))
         (token (%random-token)))
    (when (%write-exclusive path token)
      (return-from session-write-lease-acquire
        (make-instance 'session-write-lease :path path :token token)))
    (error 'session-already-owned-error :session-id id)))

(defun %lease-identity (path)
  "PATH's `(DEV . INO)', or NIL when it does not exist."
  (handler-case
      (let ((stat (sb-posix:stat path)))
        (cons (sb-posix:stat-dev stat) (sb-posix:stat-ino stat)))
    (sb-posix:syscall-error () nil)))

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
