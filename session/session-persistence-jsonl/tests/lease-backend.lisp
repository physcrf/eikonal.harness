;;;; lease-backend.lisp --- the backend half of lease.spec.ts that phase A deferred
;;;;
;;;; Phase A ported `lease.spec.ts`'s cases whose subject is `SessionWriteLease'
;;;; itself.  This file ports the cases that drive the lease through the plugin:
;;;; exclusion between two backend instances over one root, the lock's lazy
;;;; acquisition at the first materializing write, and the lock's absence while a
;;;; session is still unmaterialized.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Synchronous and `O_EXCL'
;;;;     The original takes a kernel `flock' through a native addon; this port's
;;;;     lock is an exclusive `session.lock' file, so two backend instances over
;;;;     one root exclude each other by the second open finding the file, which is
;;;;     the same observable behavior.
;;;;
;;;; Not ported, with the reason:
;;;;   - 'surfaces a filesystem refusal opening the lock file', 'surfaces a
;;;;     non-contention flock failure', 'maps the EWOULDBLOCK contention spelling
;;;;     to already-owned', 'surfaces a lock-path stat refusal from the inode
;;;;     verification', 'retries when the locked inode is no longer the lock path
;;;;     ...', 'retries when the lock path vanishes under the verify read', and
;;;;     'gives up as already-owned when the lock path never stabilizes' inject
;;;;     native `flock'/`stat' failures the `O_EXCL' path has no counterpart for;
;;;;     phase A records the substitution and its token-ownership case.
;;;;   - 'removing the lock file forfeits a wedged holder ...' is phase A's
;;;;     token-ownership case at the lease level.
;;;;   - 'a failing lock release still frees the in-process claim on close', 'a
;;;;     write-open failure with a failing release aggregates both ...', and 'a
;;;;     drain failure and a release failure reject close as one AggregateError'
;;;;     inject a release failure through a prototype spy; there is no seam here
;;;;     to fail one release.

(in-package #:eikonal.harness.session.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

(test lease-excludes-a-second-instance-while-live-and-admits-after-close
  (let* ((first (mount-jsonl)) (second (mount-jsonl :root (backend-fixture-root first)))
         (p1 (backend-fixture-backend first)) (p2 (backend-fixture-backend second))
         (holder (session-persistence-create p1 (meta-header "excluded" "/work"))))
    (session-handle-append holder (backend-log))
    ;; The materialized duplicate is an existence fact, the write open an
    ;; ownership one.
    (is (typep (signalled-condition (lambda () (session-persistence-create p2 (meta-header "excluded" "/work"))))
               'session-already-exists-error))
    (is (typep (signalled-condition (lambda () (session-persistence-open p2 "excluded" :write)))
               'session-already-owned-error))
    ;; Readers never touch the lock.
    (let ((reader (session-persistence-open p2 "excluded" :read)))
      (is (same #(0 1) (map 'vector (lambda (event) (getf event :seq))
                            (session-handle-read-result-events (session-handle-read reader)))))
      (session-handle-close reader))
    (session-handle-close holder)
    ;; After close the kernel lock is gone and a successor admits.
    (let ((writer (session-persistence-open p2 "excluded" :write)))
      (session-handle-append writer (backend-second-turn 2))
      (session-handle-close writer))
    (fixture-dispose first)
    (fixture-dispose second)))

(test lease-write-opening-an-absent-session-leaves-no-lock-residue
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    (is (typep (signalled-condition (lambda () (session-persistence-open backend "absent" :write)))
               'session-persistence-not-found-error))
    (is (not (exists-p (make-path root +lease-filename+))))
    (fixture-dispose f)))

(test lease-write-opening-an-absent-id-under-an-existing-project-directory-reports-not-found
  (let* ((f (mount-jsonl)) (backend (backend-fixture-backend f)))
    (write-log backend (meta-header "present-sibling" "/work") (backend-log))
    (is (typep (signalled-condition (lambda () (session-persistence-open backend "absent-sibling" :write)))
               'session-persistence-not-found-error))
    (fixture-dispose f)))

(test lease-a-never-materialized-create-leaves-no-filesystem-footprint
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (handle (session-persistence-create backend (meta-header "erased" "/work"))))
    ;; The lock is taken only at the first materializing write, so an
    ;; unmaterialized session creates neither its directory nor a lock file.
    (is (not (exists-p (session-dir root "/work" "erased"))))
    (session-handle-close handle)
    (is (not (exists-p (session-dir root "/work" "erased"))))
    (is (null (session-persistence-stat backend "erased")))
    (fixture-dispose f)))

(test lease-materialization-publishes-the-lock-before-the-first-log-bytes
  (let* ((first (mount-jsonl)) (second (mount-jsonl :root (backend-fixture-root first)))
         (p1 (backend-fixture-backend first)) (p2 (backend-fixture-backend second))
         (root (backend-fixture-root first))
         (creator (session-persistence-create p1 (meta-header "lazy-lock" "/work"))))
    (session-handle-append creator (backend-log))
    ;; The materializing append acquired and retained the lock.
    (is (exists-p (make-path (session-dir root "/work" "lazy-lock") +lease-filename+)))
    (is (typep (signalled-condition (lambda () (session-persistence-open p2 "lazy-lock" :write)))
               'session-already-owned-error))
    ;; A later append reuses the held lock rather than re-acquiring.
    (session-handle-append creator (backend-second-turn 2))
    (session-handle-close creator)
    (let ((reopened (session-persistence-open p2 "lazy-lock" :write)))
      (session-handle-close reopened))
    (fixture-dispose first)
    (fixture-dispose second)))

(test lease-an-explicitly-flushed-empty-session-takes-the-lock-with-its-header
  (let* ((first (mount-jsonl)) (second (mount-jsonl :root (backend-fixture-root first)))
         (p1 (backend-fixture-backend first)) (p2 (backend-fixture-backend second))
         (creator (session-persistence-create p1 (meta-header "flush-lock" "/work"))))
    (session-handle-flush creator)
    (is (typep (signalled-condition (lambda () (session-persistence-open p2 "flush-lock" :write)))
               'session-already-owned-error))
    (session-handle-close creator)
    (fixture-dispose first)
    (fixture-dispose second)))
