;;;; atomic.lisp --- durable atomic whole-file replacement
;;;;
;;;; Port of `src/atomic.ts'.
;;;;
;;;; Publish protocol: write a same-directory temp file at #o600, fsync it, then
;;;; rename it over the target.  The rename is an atomic replace on POSIX, and
;;;; replacement is the intended semantic here — unlike the session-log backend's
;;;; link-then-unlink no-clobber protocol, a unit file has exactly one writer per
;;;; process and last-write-wins is correct.  After the rename the parent
;;;; directory is fsynced so the new entry is crash-durable.
;;;;
;;;; Differences from the original:
;;;;
;;;;   This file exists; the repo's EIKONAL.HARNESS.UTIL.ATOMIC-WRITE is deliberately not used
;;;;     That package states "Crash durability (fsync) is out of scope": it writes
;;;;     a temp sibling and renames it, which is atomic but not durable.  This
;;;;     backend's contract is stronger — "each single call is atomic on the medium
;;;;     and durable once it answers" (`eikonal.harness.storage.storage' backend.lisp) — so the
;;;;     fsync calls are the reason this port cannot reuse that one.  `atomic.ts'
;;;;     is ported as this system's own file for exactly that difference.
;;;;   The rename's Windows retry is not ported
;;;;     The original notes libuv maps `rename' to a replacing move on Windows;
;;;;     this port's platform is POSIX, where the rename replaces directly.
;;;;   The directory fsync has no Windows guard
;;;;     The original returns early on Windows.  This port runs on POSIX and
;;;;     fsyncs the parent unconditionally; the seam is in `fs.lisp'.
;;;;   A failure removes the temp file and re-signals
;;;;     Same as the original's `catch' around the whole sequence, which removes
;;;;     the temp file with `force' and rethrows.

(in-package #:eikonal.harness.storage.storage-json)

(defun %temp-path (target)
  "A fresh same-directory temp path for TARGET.

The temp file is a sibling so the rename never crosses a filesystem, which is
what makes it atomic; the random suffix is unguessable so a contender cannot
win by creating it first."
  (%join-path (%parent-directory target)
              (format nil ".~a.tmp" (%random-hex 16))))

(defun %write-exclusive (path data)
  "Create PATH exclusively at #o600 and write DATA, fsyncing it before close.

The exclusive create means a symlink planted at PATH is refused rather than
followed, and the fresh inode carries its private mode from its first moment."
  (let ((descriptor (sb-posix:open path
                                   (logior sb-posix:o-wronly sb-posix:o-creat sb-posix:o-excl)
                                   #o600))
        (stream nil))
    ;; One close per path, as the original's `finally' has: the stream owns the
    ;; descriptor once it exists, so closing the raw number as well could take out
    ;; an unrelated fd another thread opened in between.
    (unwind-protect
         (progn
           (setf stream (sb-sys:make-fd-stream descriptor :output t
                                                          :element-type 'character
                                                          :external-format :utf-8
                                                          :name path))
           (write-string data stream)
           ;; The stream's own buffer must reach the descriptor before the fsync
           ;; covers it.
           (force-output stream)
           (sb-posix:fsync descriptor))
      (if stream
          (close stream)
          (ignore-errors (sb-posix:close descriptor))))))

(defun write-atomic (path data)
  "Durably replace PATH with DATA, or leave PATH exactly as it was.

PATH is a path string and DATA the full new content.  A reader observes either
the old or the new complete content, never a partial write, and the replacement
is on stable storage once this returns."
  (let ((temp (%temp-path path))
        (committed nil))
    (unwind-protect
         (progn
           (%write-exclusive temp data)
           (%rename temp path)
           (%fsync-directory (%parent-directory path))
           (setf committed t))
      (unless committed
        (%delete-file temp))))
  (values))
