;;;; lease.lisp --- the ported lease cases of lease.spec.ts
;;;;
;;;; The cases whose subject is `SessionWriteLease' itself, restated for the
;;;; `O_EXCL' lock-file substitution `lease.lisp' records.  Upstream's kernel
;;;; `flock' is released by closing a descriptor and its lock file deliberately
;;;; survives; an `O_EXCL' lock is released by removing the file, so the
;;;; "never removes the lock file" case becomes "idempotent and removes the file
;;;; it owns, admitting a successor", and the inode-churn cases become the
;;;; token-ownership case below.
;;;;
;;;; Deferred to phase B (subject: the `JsonlSessionPersistence' plugin), with the
;;;; original's case names:
;;;;   - 'excludes a second instance while the holder is live, and admits it after
;;;;     close' (its backend half)
;;;;   - 'write-opening an absent session leaves no lock residue'
;;;;   - 'write-opening an absent id under an existing project directory ...'
;;;;   - 'a never-materialized create leaves no filesystem footprint at all'
;;;;   - 'materialization publishes the lock before the first log bytes ...'
;;;;   - 'an explicitly flushed empty session takes the lock with its header'
;;;;   - 'a failing lock release still frees the in-process claim on close'
;;;;   - 'a write-open failure with a failing release aggregates both ...'
;;;;   - 'a drain failure and a release failure reject close as one AggregateError'
;;;;   - the three injected-flock/injected-stat cases (265..335): there is no
;;;;     native `flock' entry to mock, and the injected `EACCES' refusals describe
;;;;     the kernel-lock path this port does not have.

(in-package #:eikonal.harness.session.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

(test lease-acquire-excludes-a-second-holder-and-admits-a-successor-after-release
  (let* ((dir (make-scratch-dir "dsh-jsonl-lease-"))
         (first (session-write-lease-acquire dir "excluded")))
    (is (session-write-lease-p first))
    (is (typep (signalled-condition (lambda () (session-write-lease-acquire dir "excluded")))
               'session-already-owned-error))
    (is (exists-p (make-path dir +lease-filename+)))
    (session-write-lease-release first)
    (let ((second (session-write-lease-acquire dir "excluded")))
      (is (session-write-lease-p second))
      (session-write-lease-release second))))

(test lease-release-is-idempotent-and-removes-the-file-it-owns
  (let* ((dir (make-scratch-dir "dsh-jsonl-lease-"))
         (lease (session-write-lease-acquire dir "solo"))
         (path (make-path dir +lease-filename+)))
    (is (exists-p path))
    (session-write-lease-release lease)
    (is (not (exists-p path)))
    ;; The second release does nothing and does not signal.
    (is (not (signals-p (lambda () (session-write-lease-release lease)))))
    (is (not (exists-p path)))))

(test lease-keeps-distinct-sessions-independently-lockable
  (let* ((root (make-scratch-dir "dsh-jsonl-lease-"))
         (a (session-write-lease-acquire (make-path root "a") "indep-a"))
         (b (session-write-lease-acquire (make-path root "b") "indep-b")))
    (is (session-write-lease-p a))
    (is (session-write-lease-p b))
    (is (exists-p (make-path (make-path root "a") +lease-filename+)))
    (is (exists-p (make-path (make-path root "b") +lease-filename+)))
    (session-write-lease-release a)
    (session-write-lease-release b)))

(test lease-removing-the-lock-file-admits-a-successor
  (let* ((dir (make-scratch-dir "dsh-jsonl-lease-"))
         (path (make-path dir +lease-filename+))
         (wedged (session-write-lease-acquire dir "wedged")))
    ;; The documented escape hatch for a live-but-stuck holder: deleting the lock
    ;; file admits a successor.
    (sb-posix:unlink path)
    (let ((successor (session-write-lease-acquire dir "wedged")))
      (is (session-write-lease-p successor))
      ;; The wedged holder's release must not remove the successor's file, which
      ;; no longer carries the wedged holder's token.
      (session-write-lease-release wedged)
      (is (exists-p path))
      (is (typep (signalled-condition (lambda () (session-write-lease-acquire dir "wedged")))
                 'session-already-owned-error))
      (session-write-lease-release successor)
      (is (not (exists-p path))))))

(test lease-acquire-creates-the-private-session-directory
  (let* ((root (make-scratch-dir "dsh-jsonl-lease-"))
         (dir (make-path (make-path root "project") "session")))
    (is (not (exists-p dir)))
    (let ((lease (session-write-lease-acquire dir "fresh")))
      (is (exists-p dir))
      (is (exists-p (make-path dir +lease-filename+)))
      ;; The directory is owner-only, as the materializing writer creates it.
      (is (eql #o700 (logand #o777 (sb-posix:stat-mode (sb-posix:lstat dir)))))
      (session-write-lease-release lease))))

(test lease-release-leaves-a-foreign-lock-file-alone
  (let* ((dir (make-scratch-dir "dsh-jsonl-lease-"))
         (path (make-path dir +lease-filename+))
         (lease (session-write-lease-acquire dir "holder")))
    ;; Simulate another process having replaced the file after this holder's own
    ;; file was removed: the token no longer matches, so release leaves it.
    (sb-posix:unlink path)
    (with-open-file (stream path :direction :output :if-exists :supersede
                                 :if-does-not-exist :create
                                 :element-type 'character :external-format :utf-8)
      (write-string "someone-else" stream))
    (session-write-lease-release lease)
    (is (exists-p path))))

;;; ---------------------------------------------------------------------------
;;; Orphaned locks: a holder that never ran close
;;; ---------------------------------------------------------------------------

(defun write-lock-file (dir text)
  "Write a lock file holding TEXT into DIR, as a crashed holder would leave it."
  (let ((path (make-path dir +lease-filename+)))
    (with-open-file (stream path :direction :output :if-exists :supersede
                                 :if-does-not-exist :create
                                 :element-type 'character :external-format :utf-8)
      (write-string text stream))
    path))

(defun find-dead-pid ()
  "A pid this host does not have."
  (loop for pid from 200000 below 200200
        when (not (eikonal.harness.session.session-persistence-jsonl::%pid-live-p pid))
          return pid
        finally (error "no dead pid found in 200000..200199")))

(test lease-reclaims-a-lock-a-crashed-holder-left-behind
  (let* ((dir (make-scratch-dir "dsh-jsonl-lease-"))
         (path (write-lock-file dir (format nil "~d-deadbeef" (find-dead-pid)))))
    (is (exists-p path))
    (let ((lease (session-write-lease-acquire dir "crashed")))
      ;; The stale file did not refuse the write-open, and the new holder owns it.
      (is (session-write-lease-p lease))
      (is (search (format nil "~d-" (sb-posix:getpid))
                  (eikonal.harness.session.session-persistence-jsonl::%read-token path)))
      (session-write-lease-release lease)
      (is (not (exists-p path))))))

(test lease-refuses-a-lock-whose-holder-is-alive
  (let ((dir (make-scratch-dir "dsh-jsonl-lease-")))
    ;; The test process is the live holder.
    (write-lock-file dir (format nil "~d-live" (sb-posix:getpid)))
    (is (typep (signalled-condition (lambda () (session-write-lease-acquire dir "live")))
               'session-already-owned-error))))

(test lease-never-reclaims-a-lock-named-by-another-host
  ;; A shared/NFS session directory: this host cannot see the other host's
  ;; process table, so reclaiming its lock could truncate events it committed.
  (let ((dir (make-scratch-dir "dsh-jsonl-lease-")))
    (write-lock-file dir (format nil "other-host/~d-foreign" (find-dead-pid)))
    (is (typep (signalled-condition (lambda () (session-write-lease-acquire dir "foreign")))
               'session-already-owned-error))
    (is (exists-p (make-path dir +lease-filename+)))))

(test lease-reclaims-a-local-host-token-with-a-dead-pid
  (let* ((dir (make-scratch-dir "dsh-jsonl-lease-"))
         (local (eikonal.harness.session.session-persistence-jsonl::%host-name))
         (path (write-lock-file dir (format nil "~a/~d-dead" local (find-dead-pid)))))
    (let ((lease (session-write-lease-acquire dir "local-crash")))
      (is (session-write-lease-p lease))
      (session-write-lease-release lease))))

(test lease-token-names-the-local-host
  (let* ((dir (make-scratch-dir "dsh-jsonl-lease-"))
         (lease (session-write-lease-acquire dir "token-host"))
         (token (eikonal.harness.session.session-persistence-jsonl::%read-token
                 (make-path dir +lease-filename+))))
    (is (search (format nil "~a/"
                         (eikonal.harness.session.session-persistence-jsonl::%host-name))
                token))
    (session-write-lease-release lease)))

(test lease-keeps-a-token-less-lock-it-cannot-judge
  (let* ((dir (make-scratch-dir "dsh-jsonl-lease-"))
         (path (write-lock-file dir "")))
    ;; A holder caught between creating the file and writing its token: the file
    ;; has no pid, so it is left alone inside the grace period ...
    (is (typep (signalled-condition (lambda () (session-write-lease-acquire dir "half")))
               'session-already-owned-error))
    ;; ... and reclaimed once it is older than that.
    (is (exists-p path))
    (let ((eikonal.harness.session.session-persistence-jsonl::+orphan-lock-grace-seconds+ -1))
      (let ((lease (session-write-lease-acquire dir "half")))
        (is (session-write-lease-p lease))
        (session-write-lease-release lease)))))
