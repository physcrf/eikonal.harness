;;;; cleanup.lisp --- startup cleanup mechanics for local spill roots
;;;;
;;;; Port of @deepseek-ai/dsh-spill-local (src/cleanup.ts).
;;;;
;;;; One best-effort pass over the spill roots: delete regular files whose mtime is
;;;; older than a cutoff, prune the session directories that came out empty, and
;;;; remove a discovered prior-default root once nothing is left in it.  Every
;;;; failure is contained and reported to a sink, so a caller can run this during
;;;; activation or disposal and never be interrupted by it.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   Times are Unix epoch seconds
;;;;     `cutoffMs` counts milliseconds from the epoch; SB-POSIX:STAT-MTIME and
;;;;     SB-POSIX:UTIMES count seconds from it, so SWEEP-SPILL-ROOTS takes its
;;;;     cutoff in seconds and the service derives it that way.  A file is deleted
;;;;     when its mtime is STRICTLY older, so a file written exactly at the
;;;;     boundary is kept.
;;;;
;;;;   The POSIX-only branches are the only branches
;;;;     The original returns early from every ownership and mode check when it
;;;;     runs on Windows or without `process.geteuid`.  There is no such platform
;;;;     here, so those early returns are gone and the checks always run.
;;;;
;;;;   A directory listing is one READDIR
;;;;     The original calls `readdir' and so does this, through
;;;;     EIKONAL.HARNESS.FS.FS-LOCAL:DIRECTORY-ENTRY-NAMES.  UIOP's two walks were tried
;;;;     first on the belief that SB-POSIX:READDIR was unusable in this build;
;;;;     it is not — its end is a null ALIEN POINTER rather than NIL, which a sap
;;;;     comparison detects — and UIOP's listing silently drops every entry SBCL
;;;;     cannot STAT, so a dangling symbolic link would go unseen.
;;;;
;;;;     A directory that cannot be opened answers no names, which is what UIOP
;;;;     answered too, so the two places where the original tells a missing
;;;;     directory apart from an empty one ask UIOP:DIRECTORY-EXISTS-P first.  A
;;;;     permission failure on the directory itself is then reported as a missing
;;;;     one, which is a bounded difference: the sweep's answer is the same in
;;;;     both cases, and neither case is reachable for a root that was just
;;;;     resolved.
;;;;
;;;;   Realpath failures are silent
;;;;     The original reports a non-ENOENT failure from `realpath` before giving
;;;;     up.  UIOP:TRUENAME* answers NIL for every failure, so this port cannot
;;;;     tell them apart and gives up quietly.  The root is then simply not swept.

(in-package #:eikonal.harness.spill.spill-local)

(alexandria:define-constant +session-dir-length+ 20
  :test #'equalp
  :documentation "How long a backend-generated session directory name is: `session-` plus 12 hex.")

(alexandria:define-constant +default-root-name-length+ 16
  :test #'equalp
  :documentation "How long a backend-generated default root name is: the prefix plus 6 characters.")

;;; ---------------------------------------------------------------------------
;;; Name shapes
;;; ---------------------------------------------------------------------------

(defun %ascii-alphanumeric-p (character)
  "Whether CHARACTER is one of `[A-Za-z0-9]`."
  (or (char<= #\0 character #\9)
      (char<= #\a character #\z)
      (char<= #\A character #\Z)))

(defun %lowercase-hex-digit-p (character)
  "Whether CHARACTER is one of `[0-9a-f]`."
  (or (char<= #\0 character #\9)
      (char<= #\a character #\f)))

(defun %default-root-name-p (name)
  "Whether NAME has the exact shape a private root is created with.

Matching the shape rather than the bare prefix is what keeps an unrelated
`dsh-spill-test-*` fixture or a foreign tool's differently shaped directory from
being mistaken for a root this backend may sweep."
  (and (= (length name) +default-root-name-length+)
       (string= +default-root-prefix+ name :end2 (length +default-root-prefix+))
       (loop for index from (length +default-root-prefix+) below (length name)
             always (%ascii-alphanumeric-p (char name index)))))

(defun %session-dir-name-p (name)
  "Whether NAME has the exact shape SESSION-DIR derives.

Only this shape is descended into, so an unrelated `session-backup` directory
under a shared configured root is never swept."
  (and (= (length name) +session-dir-length+)
       (string= "session-" name :end2 8)
       (loop for index from 8 below +session-dir-length+
             always (%lowercase-hex-digit-p (char name index)))))

;;; ---------------------------------------------------------------------------
;;; Trust
;;; ---------------------------------------------------------------------------

(defun %trusted-directory-p (stats)
  "Whether another local user cannot replace children of the directory STATS describes."
  (and (sb-posix:s-isdir (sb-posix:stat-mode stats))
       (eql (sb-posix:stat-uid stats) (sb-posix:geteuid))
       (zerop (logand (sb-posix:stat-mode stats) #o022))))

(defun %root-identity (stats)
  "The device and inode STATS reports, as one string that de-duplicates aliases."
  (format nil "~d:~d" (sb-posix:stat-dev stats) (sb-posix:stat-ino stats)))

(defun %protected-ancestors-p (path)
  "Whether no ancestor of PATH lets another local user replace the child below it.

A sticky writable ancestor is safe, because the child is owned by the current user
and only its owner may replace it; that is what admits a per-process root below
`/tmp`."
  (let ((current-uid (sb-posix:geteuid))
        (child path)
        (child-stats (sb-posix:lstat path)))
    (loop
      (let ((parent (%parent child)))
        (when (string= parent child) (return t))
        (let* ((stats (sb-posix:lstat parent))
               (mode (sb-posix:stat-mode stats)))
          (unless (sb-posix:s-isdir mode) (return nil))
          (let ((writable-by-others (not (zerop (logand mode #o022))))
                (sticky (not (zerop (logand mode #o1000)))))
            (when (and writable-by-others (not sticky)) (return nil))
            (when (and writable-by-others
                       (/= (sb-posix:stat-uid child-stats) current-uid))
              (return nil)))
          (setf child parent
                child-stats stats))))))

;;; ---------------------------------------------------------------------------
;;; Warning sink
;;; ---------------------------------------------------------------------------

(defun warn-safely (warn message)
  "Report MESSAGE through WARN without letting WARN's own failure escape.

The sink is an observational callback, so cleanup stays best-effort even when the
logger behind it signals."
  (handler-case (funcall warn message)
    (error () nil)))

;;; ---------------------------------------------------------------------------
;;; Resolving a root
;;; ---------------------------------------------------------------------------

(defun %resolve-sweep-root (path allow-symlink warn)
  "Resolve PATH to a trusted root, or answer (VALUES NIL NIL).

A configured root may be a symlink and is then followed; discovery passes NIL for
ALLOW-SYMLINK, so a symlink cannot impersonate a default root.  Answers
(VALUES CANONICAL-PATH IDENTITY) for a directory owned by the current user, not
writable by group or others, and reachable through ancestors no other user could
replace.  Every other outcome is reported to WARN and answers NIL."
  (let ((initial (handler-case (sb-posix:lstat path)
                   (sb-posix:syscall-error (condition)
                     (unless (is-errno condition sb-posix:enoent)
                       (warn-safely warn (format nil "spill-local: failed to inspect root ~a: ~a"
                                                 path condition)))
                     (return-from %resolve-sweep-root (values nil nil))))))
    (cond ((sb-posix:s-islnk (sb-posix:stat-mode initial))
           (unless allow-symlink (return-from %resolve-sweep-root (values nil nil))))
          ((not (%trusted-directory-p initial))
           (warn-safely warn
                        (format nil "spill-local: skipped unsafe root ~a: expected a directory owned by the current user and not writable by group or others"
                                path))
           (return-from %resolve-sweep-root (values nil nil)))))
  (let ((canonical (uiop:truename* path)))
    (unless canonical
      (return-from %resolve-sweep-root (values nil nil)))
    (setf canonical (%trim-slashes (namestring canonical)))
    (let ((stats (handler-case (sb-posix:lstat canonical)
                   (sb-posix:syscall-error (condition)
                     (unless (is-errno condition sb-posix:enoent)
                       (warn-safely warn (format nil "spill-local: failed to resolve root ~a: ~a"
                                                 path condition)))
                     (return-from %resolve-sweep-root (values nil nil)))))
          (protected (handler-case (%protected-ancestors-p canonical)
                       (sb-posix:syscall-error (condition)
                         (unless (is-errno condition sb-posix:enoent)
                           (warn-safely warn
                                        (format nil "spill-local: failed to inspect ancestors of root ~a: ~a"
                                                canonical condition)))
                         (return-from %resolve-sweep-root (values nil nil))))))
      (unless (and (%trusted-directory-p stats) protected)
        (warn-safely warn
                     (format nil "spill-local: skipped unsafe root ~a: expected a current-user-owned directory with protected write and ancestor permissions"
                             canonical))
        (return-from %resolve-sweep-root (values nil nil)))
      (values canonical (%root-identity stats)))))

;;; ---------------------------------------------------------------------------
;;; Directory entries
;;; ---------------------------------------------------------------------------

(defun %directory-entries (directory)
  "The names directly under DIRECTORY, files and subdirectories alike.

READDIR, through EIKONAL.HARNESS.FS.FS-LOCAL:DIRECTORY-ENTRY-NAMES, rather than UIOP's two
walks: UIOP's listing drops every entry SBCL cannot STAT, which is exactly the
dangling symbolic link this sweep must still see.  A directory that cannot be
opened answers no names, which is what UIOP's walks answered too; the callers
check existence first, so this is the race in which the directory went away
between that check and this read."
  (handler-case (eikonal.harness.fs.fs-local:directory-entry-names directory)
    (sb-posix:syscall-error () '())))

;;; ---------------------------------------------------------------------------
;;; Deleting
;;; ---------------------------------------------------------------------------

(defun unlink-idempotent (path warn)
  "Delete the file PATH, treating a concurrent disappearance as success.

Another process may unlink the same file between the scan and this call, and
ENOENT then means the goal already holds.  Any other failure is reported and
swallowed."
  (handler-case (sb-posix:unlink path)
    (sb-posix:syscall-error (condition)
      (unless (is-errno condition sb-posix:enoent)
        (warn-safely warn (format nil "spill-local: failed to delete ~a: ~a"
                                  path condition))))))

(defun %rmdir-contained (path warn what)
  "Remove the empty directory PATH, containing every failure.

WHAT names the removal in a failure message.  Answers whether the directory went
away; a directory that is already gone or that something was added to is not
reported, because both are races rather than faults."
  (handler-case (progn (sb-posix:rmdir path) t)
    (sb-posix:syscall-error (condition)
      (unless (or (is-errno condition sb-posix:enoent)
                  (is-errno condition sb-posix:enotempty))
        (warn-safely warn (format nil "spill-local: failed to ~a ~a: ~a"
                                  what path condition)))
      nil)))

;;; ---------------------------------------------------------------------------
;;; Sweeping
;;; ---------------------------------------------------------------------------

(defun make-sweep-root (path prune-when-empty)
  "One root for the sweep to cover.

PRUNE-WHEN-EMPTY says whether the root itself may be removed once its empty
session directories are pruned.  It is set for a discovered prior-default root —
one per past process, which would otherwise accumulate empty forever — and never
for the active root the live process is still writing into."
  (list :path path :prune-when-empty prune-when-empty))

(defun sweep-root-path (root)
  "The absolute spill root ROOT covers."
  (getf root :path))

(defun sweep-root-prune-when-empty (root)
  "Whether ROOT itself may be pruned once it is empty."
  (getf root :prune-when-empty))

(defun %sweep-session-dir (directory cutoff warn)
  "Delete expired regular files in DIRECTORY and answer whether it came out empty.

Only regular files expire.  A symlink or any other special entry is left
untouched, and since the stat does not follow a link, a planted symlink can
neither be deleted nor redirect the age check.  One unreadable entry does not
abort the directory."
  (if (uiop:directory-exists-p directory)
      (let ((names (%directory-entries directory))
            (reclaimed 0))
        (dolist (name names)
          (let ((path (%join directory name)))
            (handler-case
                (let* ((stats (sb-posix:lstat path))
                       (mode (sb-posix:stat-mode stats)))
                  (when (and (sb-posix:s-isreg mode)
                             (< (sb-posix:stat-mtime stats) cutoff))
                    (unlink-idempotent path warn)
                    (incf reclaimed)))
              (sb-posix:syscall-error (condition)
                (if (is-errno condition sb-posix:enoent)
                    (incf reclaimed)
                    (warn-safely warn (format nil "spill-local: failed to stat ~a: ~a"
                                              path condition)))))))
        (= reclaimed (length names)))
      (progn (warn-safely warn (format nil "spill-local: failed to read ~a" directory))
             nil)))

(defun %sweep-root (root cutoff warn)
  "Sweep one resolved ROOT: its session directories, then the root itself.

A root that is not there is left alone in silence, which is the original's answer
to a readdir ENOENT: the common case of a root no spill was ever written to."
  (let ((path (sweep-root-path root)))
    (when (uiop:directory-exists-p path)
      (let ((emptiable t))
        (dolist (name (%directory-entries path))
          (if (%session-dir-name-p name)
              ;; an unrelated sibling blocks pruning the root but is not touched
              (let ((directory (%join path name)))
                (handler-case
                    (let* ((stats (sb-posix:lstat directory))
                           (mode (sb-posix:stat-mode stats)))
                      (cond ((not (%trusted-directory-p stats))
                             (warn-safely warn
                                          (format nil "spill-local: skipped unsafe session directory ~a"
                                                  directory))
                             (setf emptiable nil))
                            ((%sweep-session-dir directory cutoff warn)
                             (unless (%rmdir-contained directory warn "prune")
                               (setf emptiable nil)))
                            (t (setf emptiable nil))))
                  (sb-posix:syscall-error (condition)
                    (unless (is-errno condition sb-posix:enoent)
                      (warn-safely warn (format nil "spill-local: failed to stat ~a: ~a"
                                                directory condition))))))
              (setf emptiable nil)))
        (when (and (sweep-root-prune-when-empty root) emptiable)
          (%rmdir-contained path warn "prune root"))))))

(defun sweep-spill-roots (roots cutoff warn)
  "Best-effort one-shot cleanup over ROOTS, deleting files older than CUTOFF.

CUTOFF is Unix epoch seconds; a file is deleted when its mtime is strictly older.
The roots are resolved and de-duplicated by filesystem identity first, so two
names for one directory are swept once, and a root that may not be pruned wins
over a name for the same directory that may.  Every filesystem and warning-sink
failure is contained, so this never signals."
  (let ((order '())
        (table (make-hash-table :test #'equal)))
    (dolist (candidate roots)
      (multiple-value-bind (path identity)
          (%resolve-sweep-root (sweep-root-path candidate) nil warn)
        (when path
          (let ((existing (gethash identity table)))
            (unless existing (push identity order))
            (setf (gethash identity table)
                  (make-sweep-root path
                                   (and (if existing
                                            (sweep-root-prune-when-empty existing)
                                            t)
                                        (sweep-root-prune-when-empty candidate))))))))
    (dolist (identity (nreverse order))
      (%sweep-root (gethash identity table) cutoff warn))))

(defun discover-default-root-records (warn base)
  "The trusted prior default roots directly under BASE, as (VALUES PATH IDENTITY).

Only names of the exact private-root shape are considered, and only real
directories the backend could have created: a symlink or a plain file that
happens to match is excluded."
  (if (uiop:directory-exists-p base)
      (loop for name in (%directory-entries base)
            when (%default-root-name-p name)
              append (multiple-value-bind (path identity)
                         (%resolve-sweep-root (%join base name) nil warn)
                       (when path (list (list :path path :identity identity)))))
      (progn (warn-safely warn (format nil "spill-local: failed to scan ~a for default roots"
                                       base))
             nil)))

(defun discover-default-roots (warn &optional base)
  "The canonical paths of the trusted prior default roots below BASE.

BASE defaults to the OS temporary directory, where PRIVATE-ROOT creates them."
  (mapcar (lambda (record) (getf record :path))
          (discover-default-root-records
           warn
           (or base (%trim-slashes (namestring (uiop:temporary-directory)))))))

(defun gather-sweep-roots (active-root warn &optional default-roots-base)
  "Gather and de-duplicate the trusted roots for one startup sweep.

Every discovered prior-default root is pruned when empty; the active root is not,
and its identity overrides a discovered match so the live target is never marked
prunable.  The active root may be a symlink, unlike a discovered one."
  (let ((order '())
        (table (make-hash-table :test #'equal)))
    (dolist (record (discover-default-root-records
                     warn
                     (or default-roots-base
                         (%trim-slashes (namestring (uiop:temporary-directory))))))
      (let ((identity (getf record :identity)))
        (unless (gethash identity table) (push identity order))
        (setf (gethash identity table) (make-sweep-root (getf record :path) t))))
    (multiple-value-bind (path identity) (%resolve-sweep-root active-root t warn)
      (when path
        (unless (gethash identity table) (push identity order))
        (setf (gethash identity table) (make-sweep-root path nil))))
    (mapcar (lambda (identity) (gethash identity table)) (nreverse order))))
