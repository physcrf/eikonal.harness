;;;; error.lisp --- model-facing guarded-mutation diagnostics
;;;;
;;;; Port of `tests/error.spec.ts': normalized unread failures, the stale-version
;;;; remedy, code preservation, and passthrough.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A remediated failure is returned, not thrown
;;;;     `remediateFsError' answers the value to throw; the cases read the
;;;;     returned condition's message and code, which `FsError' keeps in its own
;;;;     slots, and its cause through the shared harness.error reader.

(in-package #:eikonal.harness.native.tool-fs/tests)

(in-suite fs-suite)

(test appends-the-re-read-remedy-to-stale-version-preserving-code-and-cause
  (let* ((original (make-fs-error "cannot edit \"x\": file changed since it was read"
                                  +fs-stale-version-code+))
         (remedied (remediate-fs-error original "x")))
    (is (typep remedied 'eikonal.harness.native.fs:fs-error))
    (is (string= "cannot edit \"x\": file changed since it was read — re-read the file, then retry"
                 (harness.error.message remedied)))
    (is (string= "FS_STALE_VERSION" (harness.error.code remedied)))
    (is (eq original (harness.error.cause remedied)))))

(test normalizes-policy-and-provider-not-observed-failures-to-one-diagnostic
  (let* ((sources (list (make-fs-error "edit requires reading \"x\" first"
                                       +fs-not-observed-code+)
                        (make-fs-error "cannot overwrite existing \"x\" without reading it first"
                                       +fs-not-observed-code+)))
         (remedied (mapcar (lambda (source) (remediate-fs-error source "x")) sources)))
    (is (equal '("cannot modify \"x\": file has not been read — read the file, then retry"
                 "cannot modify \"x\": file has not been read — read the file, then retry")
               (mapcar #'harness.error.message remedied)))
    (is (equal '("FS_NOT_OBSERVED" "FS_NOT_OBSERVED")
               (mapcar #'harness.error.code remedied)))
    (is (equal sources (mapcar #'harness.error.cause remedied)))))

(test leaves-other-fs-error-codes-untouched
  (let ((original (make-fs-error "no match anywhere" "FS_EDIT_NOT_FOUND")))
    (is (eq original (remediate-fs-error original "x")))))

(test leaves-non-fs-error-values-untouched
  (let ((original (make-instance 'simple-error :format-control "boom")))
    (is (eq original (remediate-fs-error original "x")))))
