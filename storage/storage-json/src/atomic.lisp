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
;;;;   The protocol is EIKONAL.HARNESS.UTIL.ATOMIC-WRITE's
;;;;     This file used to carry its own copy, because that package documented
;;;;     crash durability as out of scope.  It now fsyncs the temp file before
;;;;     the rename and the parent directory after it, so the two callers share
;;;;     one implementation: this wrapper states the unit-file mode (#o600) and
;;;;     the storage contract, and the util package owns the syscall sequence.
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

(defun write-atomic (path data)
  "Durably replace PATH with DATA, or leave PATH exactly as it was.

PATH is a path string and DATA the full new content.  A reader observes either
the old or the new complete content, never a partial write, and the replacement
is on stable storage once this returns.

The mode is #o600 because a unit file is private to its writer, which is the
mode the original's temp file carries.  The util package creates missing parent
directories; this backend also creates them before its callers reach here."
  (eikonal.harness.util.atomic-write:write-file-atomic path data :mode #o600)
  (values))
