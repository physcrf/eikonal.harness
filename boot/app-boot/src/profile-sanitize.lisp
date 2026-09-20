;;;; profile-sanitize.lisp --- recovering a profile without loading it
;;;;
;;;; Port of `profile-sanitize.ts` from `packages/boot/app-boot`.
;;;;
;;;; Filesystem recovery for a caller that owns profile shutdown and write
;;;; exclusion.  The user patch layer is moved aside rather than deleted, so a
;;;; boot that a broken layer would have failed can be retried from a known
;;;; bundle list while the layer is still on disk to inspect.
;;;;
;;;; The original detects an absent patch file by the `ENOENT` a failed rename
;;;; returns.  This port asks whether the file exists and then renames, which is
;;;; the same answer: the caller holds write exclusion for the profile, so nothing
;;;; can appear in the window between the two, and any other rename failure still
;;;; propagates.

(in-package #:dsh.boot.app-boot)

(defun %unix-milliseconds ()
  "The current Unix time in milliseconds.

The original's `Date.now()`, which names a backup so two recoveries of the same
profile do not collide.  `GET-UNIVERSAL-TIME` counts whole seconds, so the
operating system is asked for the sub-second part.  `UNIX-GETTIMEOFDAY` answers
with a success flag ahead of the two time fields, which a real clock never
clears, so it is ignored."
  (multiple-value-bind (success seconds microseconds) (sb-unix:unix-gettimeofday)
    (declare (ignore success))
    (+ (* seconds 1000) (floor microseconds 1000))))

(defun sanitize-profile (bin-name profile-dir bundles)
  "Back up the profile patch layer and retain only the caller's BUNDLES.

The caller must stop the profile and exclude concurrent writes to it.  Installed
packages and other manifest fields are preserved; the patch layer is never
parsed, so a layer that cannot be read still gets out of the way.  Failures
propagate and may leave completed changes in place for a retry.

Returns the backup path, or NIL when there was no patch layer to move aside."
  (let* ((manifest-path (dsh.util.home-paths:join-path profile-dir
                                                       +profile-manifest-filename+))
         (manifest (unless (file-absent-p manifest-path)
                     (read-profile-manifest bin-name profile-dir)))
         (patch-path (dsh.util.home-paths:join-path profile-dir +profile-patch-filename+))
         (base (format nil "~a.bak-~d" patch-path (%unix-milliseconds)))
         (backup base)
         (ordinal 0))
    ;; Caller-owned write exclusion keeps the selected destination absent until
    ;; the rename, so the first free ordinal is the one that will be free.
    (loop while (not (file-absent-p backup))
          do (incf ordinal)
             (setf backup (format nil "~a-~d" base ordinal)))
    (if (file-absent-p patch-path)
        (setf backup nil)
        (uiop:rename-file-overwriting-target patch-path backup))
    (when manifest
      (write-profile-bundles profile-dir manifest bundles))
    backup))
