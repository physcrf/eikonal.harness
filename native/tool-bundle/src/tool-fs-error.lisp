;;;; error.lisp --- model-facing diagnostics for guarded-mutation failures
;;;;
;;;; Port of `fs/tool-fs/src/error.ts'.  Providers and policies retain
;;;; operation-specific causes, while this package owns the stable message shown to
;;;; the model.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A remediated failure is a fresh FS-ERROR
;;;;     The original returns `new FsError(...)' with the original as its cause and
;;;;     preserves the code; MAKE-FS-ERROR carries the same code slot and the
;;;;     `:CAUSE' the seam already accepts, so nothing else changes.

(in-package #:eikonal.harness.native.tool-fs)

(defun remediate-fs-error (error display-path)
  "Render the stable model-facing diagnostic for a guarded-mutation failure.

FS_STALE_VERSION keeps the provider's reason and appends its re-read remedy;
FS_NOT_OBSERVED replaces operation-specific policy text with one path-aware
reason and read remedy.  Both preserve the original's code, and anything else is
returned untouched."
  (if (not (typep error 'fs-error))
      error
      (let ((code (harness.error.code error)))
        (cond
          ((string= code +fs-not-observed-code+)
           (make-fs-error
            (format nil "cannot modify \"~a\": file has not been read — read the file, then retry"
                    display-path)
            code :cause error))
          ((string= code +fs-stale-version-code+)
           (make-fs-error
            (format nil "~a — re-read the file, then retry"
                    (harness.error.message error))
            code :cause error))
          (t error)))))
