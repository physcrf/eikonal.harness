;;;; containment.lisp --- path containment for the filesystem sandbox
;;;;
;;;; Port of `packages/fs/fs-sandbox/src/containment.ts'.  Determine whether a
;;;; canonical target is a writable root or lies beneath it.  Canonical spellings
;;;; take the fast lexical path; filesystem identity supplies the conservative
;;;; fallback for alias-equivalent roots such as Windows 8.3 names and casing.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Case sensitivity defaults to the host convention, spelled out
;;;;     `process.platform !== 'win32'' is `T': this port runs on POSIX, where
;;;;     lexical comparison preserves case.  The argument stays so a caller — and
;;;;     the ported case-insensitivity test — can ask for the other reading.
;;;;
;;;;   `stat' is SB-POSIX:STAT, and `ENOENT'/`ENOTDIR' mean "missing"
;;;;     `statIfPresent' returns `undefined' for exactly those two errnos and
;;;;     rethrows every other failure; SB-POSIX signals a SYSCALL-ERROR whose
;;;;     errno is read the same way.
;;;;
;;;;   `dirname' is a local helper
;;;;     The port has no `path.dirname', and the local backend's own helper is
;;;;     private, so the walk owns a six-line one.  It answers `/` for a path
;;;;     whose only segment is the root, which is the parent `dirname("/")'
;;;;     answers and the termination the walk needs.

(in-package #:eikonal.harness.native.fs-sandbox)

;;; ---------------------------------------------------------------------------
;;; The lexical fast path
;;; ---------------------------------------------------------------------------

(defun %comparable-path (path case-sensitive)
  "PATH with case folded away when comparisons are case-insensitive."
  (if case-sensitive path (string-downcase path)))

(defun %is-lexically-under (path root case-sensitive)
  "Whether PATH is ROOT or below it by spelling alone.

The root keeps a trailing separator in the answer only when it already has one,
so a root that is itself the filesystem root matches everything beneath it."
  (let ((target (%comparable-path path case-sensitive))
        (comparable-root (%comparable-path root case-sensitive)))
    (or (string= target comparable-root)
        (let* ((prefix (if (char= #\/ (char comparable-root
                                           (1- (length comparable-root))))
                           comparable-root
                           (concatenate 'string comparable-root "/")))
               (count (length prefix)))
          (and (>= (length target) count)
               (string= prefix target :end2 count))))))

;;; ---------------------------------------------------------------------------
;;; The identity fallback
;;; ---------------------------------------------------------------------------

(defun %dirname (path)
  "PATH without its last segment, or the root when there is nothing left.

The counterpart of `path.dirname' for an absolute path: `/a/b' answers `/a',
`/a' answers `/`, and `/` answers `/`, which is the fixpoint the ancestor walk
stops at."
  (let ((trimmed (string-right-trim "/" path)))
    (if (zerop (length trimmed))
        "/"
        (let ((slash (position #\/ trimmed :from-end t)))
          (cond ((null slash) ".")
                ((zerop slash) "/")
                (t (subseq trimmed 0 slash)))))))

(defun %stat-if-present (path)
  "PATH's stat, or NIL when it is missing.

`ENOENT' and `ENOTDIR' are the two codes the original treats as absence: the
first is a missing path and the second a regular-file segment, which names no
directory to descend into.  Every other failure is a host fault and propagates."
  (handler-case (sb-posix:stat path)
    (sb-posix:syscall-error (condition)
      (let ((errno (sb-posix:syscall-errno condition)))
        (if (or (eql errno sb-posix:enoent)
                (eql errno sb-posix:enotdir))
            nil
            (error condition))))))

(defun %same-identity (left right)
  "Whether two stats describe the same filesystem object."
  (and (= (sb-posix:stat-dev left) (sb-posix:stat-dev right))
       (= (sb-posix:stat-ino left) (sb-posix:stat-ino right))))

(defun %identity-under-p (path root)
  "Whether PATH's nearest existing ancestor is ROOT, by filesystem identity.

This recognizes alias-equivalent spellings — a long name against its 8.3 form, or
a casing difference on a case-preserving volume — without weakening containment
to a textual approximation: the answer follows what the filesystem says the
object is."
  (let ((root-info (%stat-if-present root)))
    (when root-info
      (block walk
        (loop for ancestor = path then (%dirname ancestor)
              do (let ((info (%stat-if-present ancestor)))
                   (when (and info (%same-identity info root-info))
                     (return-from walk t)))
                 (when (string= (%dirname ancestor) ancestor)
                   (return-from walk nil)))))))

;;; ---------------------------------------------------------------------------
;;; Containment
;;; ---------------------------------------------------------------------------

(defun is-path-under (path root &optional (case-sensitive t))
  "Whether PATH is ROOT or a descendant of it.

The lexical fast path handles normal canonical spellings; when the two spellings
differ, PATH's existing ancestors are compared with ROOT by filesystem identity,
so an alias-equivalent root still contains its target.  PATH may end in a missing
suffix — an ancestor is then the deepest existing segment.

Answers whether ROOT contains PATH.  A root that does not exist matches nothing,
which is the conservative outcome: a grant that names nothing grants nothing."
  (or (%is-lexically-under path root case-sensitive)
      (%identity-under-p path root)))
