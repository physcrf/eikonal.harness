;;;; cleanup.lisp --- the startup sweep
;;;;
;;;; The original's specs split these two ways: a few call `sweepSpillRoots`
;;;; directly (for a cutoff read back from the filesystem, or a warning sink the
;;;; test owns), and the rest drive the fiber-owned startup sweep through a
;;;; subclass whose GATHER-ROOTS is seamed.  Here that subclass is SWEPT-STORE,
;;;; and RUN-SWEEP/RUN-DISCOVERING-SWEEP are the two entry points.

(in-package #:eikonal.harness.spill.spill-local/tests)

(in-suite spill-local-suite)

(defun quiet-warn (message)
  "A sink that discards MESSAGE, for a sweep whose warnings are not under test."
  (declare (ignore message))
  nil)

;;; ---------------------------------------------------------------------------
;;; Expiry
;;; ---------------------------------------------------------------------------

(test the-sweep-deletes-files-older-than-the-cutoff-and-keeps-fresh-ones
  (let* ((root (make-scratch-dir))
         (directory (session-dir root "sess-1"))
         (old (join directory "old.txt"))
         (fresh (join directory "fresh.txt")))
    (make-directory directory)
    (write-aged old "x" 40)
    (write-aged fresh "y" 1)
    (run-sweep root (list (active root)))
    (is (not (exists-p old)))
    (is (exists-p fresh))))

(test the-sweep-keeps-a-file-exactly-at-the-boundary
  "Only a STRICTLY older mtime expires.  The cutoff is read back from the file
itself, because a filesystem may round a timestamp written through UTIMES and the
comparison is exact."
  (let* ((root (make-scratch-dir))
         (directory (session-dir root "sess-1"))
         (boundary (join directory "boundary.txt")))
    (make-directory directory)
    (touch-aged (write-file boundary "x") 30)
    (sweep-spill-roots (list (active root))
                       (sb-posix:stat-mtime (sb-posix:stat boundary))
                       #'quiet-warn)
    (is (exists-p boundary))))

(test a-cleanup-period-of-zero-sweeps-nothing
  "Zero disables cleanup: the sweep is not even registered, so an ancient file
survives."
  (let* ((root (make-scratch-dir))
         (directory (session-dir root "sess-1"))
         (old (join directory "old.txt")))
    (make-directory directory)
    (write-aged old "x" 400)
    (run-sweep root (list (active root)) 0)
    (is (exists-p old))))

;;; ---------------------------------------------------------------------------
;;; Pruning
;;; ---------------------------------------------------------------------------

(test the-sweep-prunes-emptied-active-session-directories
  "An active session directory that came out empty is pruned; one that still holds
a fresh file is left alone."
  (let* ((root (make-scratch-dir))
         (emptied (session-dir root "emptied"))
         (kept (session-dir root "kept")))
    (make-directory emptied)
    (make-directory kept)
    (write-aged (join emptied "a.txt") "x" 40)
    (write-aged (join kept "fresh.txt") "y" 1)
    (run-sweep root (list (active root)))
    (is (not (exists-p emptied)))
    (is (exists-p kept))))

(test the-sweep-prunes-an-emptied-discovered-root-but-never-the-active-one
  "A discovered prior-default root is pruned once its session directories are
gone, because it accumulates one per past process.  The active root survives even
when fully emptied, because the live process still writes into it."
  (let* ((root (make-scratch-dir))
         (prior (make-scratch-dir +default-root-prefix+))
         (prior-directory (session-dir prior "old-sess"))
         (active-directory (session-dir root "sess-1")))
    (make-directory prior-directory)
    (make-directory active-directory)
    (write-aged (join prior-directory "old.txt") "x" 40)
    (write-aged (join active-directory "old.txt") "x" 40)
    (run-sweep root (list (make-sweep-root prior t) (active root)))
    (is (not (exists-p prior)))
    (is (exists-p root))
    (is (not (exists-p active-directory)))))

(test the-sweep-keeps-a-discovered-root-that-still-holds-a-fresh-file
  (let* ((prior (make-scratch-dir +default-root-prefix+))
         (directory (session-dir prior "sess")))
    (make-directory directory)
    (write-aged (join directory "fresh.txt") "y" 1)
    (run-sweep prior (list (make-sweep-root prior t)))
    (is (exists-p prior))
    (is (exists-p directory))))

(test the-sweep-de-duplicates-repeated-roots-and-lets-non-prunable-status-win
  "Three names for one directory are swept once, and the non-prunable entry wins,
so the emptied root itself survives."
  (let* ((root (make-scratch-dir))
         (directory (session-dir root "sess-1"))
         (old (join directory "old.txt")))
    (make-directory directory)
    (write-aged old "x" 40)
    (sweep-spill-roots (list (make-sweep-root root t)
                             (make-sweep-root root nil)
                             (make-sweep-root root t))
                       (- (unix-now) (* 30 +day+))
                       #'quiet-warn)
    (is (not (exists-p directory)))
    (is (exists-p root))))

;;; ---------------------------------------------------------------------------
;;; What the sweep refuses to touch
;;; ---------------------------------------------------------------------------

(test the-sweep-skips-a-symlink-inside-a-session-directory-and-unrelated-siblings
  "A symlink pointing at an old file must not be followed or deleted, so its
session directory is not empty and is not pruned either.  A non-session sibling
under a shared root is not a session directory and is left untouched."
  (let* ((root (make-scratch-dir))
         (directory (session-dir root "sess-1"))
         (target (join root "target.txt"))
         (link (join directory "link.txt"))
         (unrelated (join root "not-a-session"))
         (unrelated-old (join unrelated "old.txt")))
    (make-directory directory)
    (write-aged target "keep" 40)
    (sb-posix:symlink target link)
    (make-directory unrelated)
    (write-aged unrelated-old "x" 40)
    (run-sweep root (list (active root)))
    (is (exists-p link))
    (is (exists-p target))
    (is (exists-p unrelated-old))))

(test the-sweep-does-not-follow-a-symlinked-session-directory
  "A directory named `session-<12hex>` that is really a symlink must never be
descended: LSTAT sees a link, so the target's files are intact and the link itself
is not removed."
  (let* ((root (make-scratch-dir))
         (victim (join root "victim"))
         (victim-old (join victim "old.txt"))
         (link (join root (concatenate 'string "session-"
                                       (make-string 12 :initial-element #\a)))))
    (make-directory victim)
    (write-aged victim-old "x" 40)
    (sb-posix:symlink victim link)
    (run-sweep root (list (active root)))
    (is (exists-p victim-old))
    (is (exists-p link))))

(test the-sweep-skips-a-session-directory-writable-by-another-local-user
  "Another local user who could write the session directory could replace a file
between the scan and the unlink, so such a directory is reported and skipped."
  (let ((*warnings* '()))
    (let* ((root (make-scratch-dir))
           (directory (session-dir root "sess-1"))
           (old (join directory "old.txt")))
      (make-directory directory)
      (write-aged old "x" 40)
      (sb-posix:chmod directory #o777)
      (sweep-spill-roots (list (active root)) (unix-now) #'capturing-warn)
      (is (exists-p old))
      (is (warned-about-p "skipped unsafe session directory")))))

(test the-sweep-covers-only-exact-session-names
  "`session-backup` and a short `session-<11hex>` match a bare prefix check but are
not names the backend mints, so their old files survive.  A real session directory
alongside them IS swept, which proves the sweep still ran."
  (let* ((root (make-scratch-dir))
         (backup (join root "session-backup"))
         (backup-old (join backup "old.txt"))
         (short (join root (concatenate 'string "session-"
                                        (make-string 11 :initial-element #\a))))
         (short-old (join short "old.txt"))
         (real (session-dir root "sess-1"))
         (real-old (join real "old.txt")))
    (make-directory backup)
    (make-directory short)
    (make-directory real)
    (write-aged backup-old "x" 40)
    (write-aged short-old "x" 40)
    (write-aged real-old "x" 40)
    (run-sweep root (list (active root)))
    (is (exists-p backup-old))
    (is (exists-p short-old))
    (is (not (exists-p real-old)))))

;;; ---------------------------------------------------------------------------
;;; Gathering roots
;;; ---------------------------------------------------------------------------

(test the-sweep-covers-the-configured-root-and-discovered-default-roots
  "The production gather-roots path, seamed only at the directory discovery scans:
a prior default root below it is emptied, pruned, and the configured root is
swept but kept."
  (let* ((root (make-scratch-dir))
         (base (make-scratch-dir))
         (prior (make-scratch-dir +default-root-prefix+ base))
         (prior-directory (session-dir prior "old-sess"))
         (prior-old (join prior-directory "old.txt"))
         (configured-directory (session-dir root "sess-1"))
         (configured-old (join configured-directory "old.txt")))
    (make-directory prior-directory)
    (make-directory configured-directory)
    (write-aged prior-old "x" 40)
    (write-aged configured-old "x" 40)
    (run-discovering-sweep root base)
    (is (not (exists-p prior-old)))
    (is (not (exists-p configured-old)))
    (is (not (exists-p prior)))
    (is (exists-p root))))

(test the-sweep-de-duplicates-an-active-root-that-is-itself-a-discovered-default
  "The configured root matches the discovered shape and lives under the scanned
base, so discovery finds it AND it is the active root.  The sweep runs once and the
active root is not pruned even though discovery would mark it prunable."
  (let* ((base (make-scratch-dir))
         (active-default (make-scratch-dir +default-root-prefix+ base))
         (directory (session-dir active-default "sess-1"))
         (old (join directory "old.txt")))
    (make-directory directory)
    (write-aged old "x" 40)
    (run-discovering-sweep active-default base)
    (is (not (exists-p old)))
    (is (exists-p active-default))))

(test the-gather-de-duplicates-a-configured-symlink-alias-by-filesystem-identity
  "A configured root that is a symlink to a discovered default root is one
directory, not two: the alias resolves to the target, the target keeps its
non-prunable status, and the target stays writable through the alias."
  (let* ((root (make-scratch-dir))
         (base (make-scratch-dir))
         (active-default (make-scratch-dir +default-root-prefix+ base))
         (alias (join root "configured-root"))
         (directory (session-dir active-default "sess-1"))
         (old (join directory "old.txt")))
    (make-directory directory)
    (write-aged old "x" 40)
    (sb-posix:symlink active-default alias)
    (let ((roots (gather-sweep-roots alias #'quiet-warn base)))
      (is (equal (list (make-sweep-root (realpath active-default) nil)) roots))
      (sweep-spill-roots roots (- (unix-now) (* 30 +day+)) #'quiet-warn))
    (is (not (exists-p old)))
    (is (exists-p active-default))
    (multiple-value-bind (path bytes) (save-text-file alias "next" "ok.txt" "ok")
      (declare (ignore bytes))
      (is (string= "ok" (read-file path))))))

(test the-gather-omits-a-missing-active-root
  "A root that was never created is simply not a sweep target."
  (let ((root (make-scratch-dir)))
    (is (null (gather-sweep-roots (join root "missing") #'quiet-warn root)))))

(test the-gather-skips-a-root-another-local-user-could-replace
  "A configured root below a group- or world-writable ancestor that is not sticky
can be swapped for a different directory, so it is reported and dropped."
  (let ((*warnings* '()))
    (let* ((root (make-scratch-dir))
           (unsafe-parent (join root "unsafe-parent"))
           (unsafe-root (join unsafe-parent "configured"))
           (directory (session-dir unsafe-root "sess-1"))
           (old (join directory "old.txt")))
      (make-directory unsafe-root)
      (make-directory directory)
      (write-aged old "x" 40)
      (sb-posix:chmod unsafe-parent #o777)
      (let ((roots (gather-sweep-roots unsafe-root #'capturing-warn
                                       (join root "missing-discovery-base"))))
        (is (null roots))
        (is (exists-p old))
        (is (warned-about-p "skipped unsafe root"))))))

;;; ---------------------------------------------------------------------------
;;; Containment
;;; ---------------------------------------------------------------------------

(test the-sweep-contains-an-unsafe-root
  "A path that is a file rather than a directory is not a valid cleanup root.
The sweep reports it and returns, never signals."
  (let ((*warnings* '()))
    (let* ((root (make-scratch-dir))
           (file (write-file (join root "not-a-dir") "x")))
      (is (null (sweep-spill-roots (list (active file)) (unix-now) #'capturing-warn)))
      (is (warned-about-p "skipped unsafe root")))))

(test the-sweep-contains-a-warning-sink-that-throws
  "The sink is observational, so a sink that signals must not turn a best-effort
sweep into a failure."
  (let* ((root (make-scratch-dir))
         (file (write-file (join root "not-a-dir") "x"))
         (calls 0))
    (flet ((sink (message)
             (declare (ignore message))
             (incf calls)
             (error "logger failed")))
      (is (null (sweep-spill-roots (list (active file)) (unix-now) #'sink)))
      (is (= 1 calls)))))

(test the-sweep-is-silent-for-a-nonexistent-root
  "A root no spill was ever written to is the common case, and it is not worth a
warning."
  (let ((*warnings* '()))
    (let ((root (make-scratch-dir)))
      (sweep-spill-roots (list (active (join root "never-created")))
                         (unix-now) #'capturing-warn)
      (is (null *warnings*)))))

;;; ---------------------------------------------------------------------------
;;; Discovery
;;; ---------------------------------------------------------------------------

(test discover-default-roots-returns-only-real-default-shaped-directories
  "Only a real directory of the exact private-root shape counts.  A file and a
symlink that both match the shape are excluded, because the backend could not have
created either."
  (let* ((base (make-scratch-dir))
         (real (make-scratch-dir +default-root-prefix+ base))
         (file (write-file (join base (concatenate 'string +default-root-prefix+
                                                   "file01"))
                           "x"))
         (link (join base (concatenate 'string +default-root-prefix+ "link01"))))
    (declare (ignore file))
    (make-directory (join base "unrelated-dir"))
    (sb-posix:symlink real link)
    (is (equal (list (realpath real))
               (discover-default-roots #'quiet-warn base)))))

(test discover-default-roots-warns-and-answers-nothing-for-an-unreadable-base
  (let ((*warnings* '()))
    (let ((root (make-scratch-dir)))
      (is (null (discover-default-roots #'capturing-warn (join root "no-such-base"))))
      (is (warned-about-p "failed to scan")))))
