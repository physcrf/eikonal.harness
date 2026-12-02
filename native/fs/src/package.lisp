;;;; package.lisp --- package definition for the native filesystem seam
;;;;
;;;; The package is the native port's own, and the native service protocol is
;;;; USEd because FILE-SYSTEM is a DEFINE-SERVICE class whose ACTIVATE and
;;;; DEACTIVATE are specializations.
;;;;
;;;; Every name in the seam is now authored here: +FS-SERVICE-NAME+, FS-ERROR and
;;;; its closed code set, the vocabulary readers, the observation-owner generic,
;;;; MAKE-FS-ERROR, the refusals in ERRORS.LISP, and the protocol generics in
;;;; SERVICE.LISP.  Nothing is imported from the retired EIKONAL.HARNESS.FS.FS.
;;;;
;;;; The key a consumer resolves the service by is +FS-SERVICE-NAME+.  The source
;;;; spells it as a string, not a symbol: EIKONAL.HARNESS.LLM.LLM resolves the
;;;; string "fs" through its reflection store, which matches by EQUAL, so the
;;;; adapter's `:provide' alist maps a native backend's own service name onto this
;;;; exact object.
;;;;
;;;; A backend in another package imports these names rather than writing a
;;;; second spelling of the class or the constants: a second FS-ERROR would be an
;;;; unrelated type no shared HANDLER-CASE could catch, and a second equal string
;;;; is still a different object for a key comparison.
;;;;
;;;; Names follow the file that owns them: a target reader is FS-TARGET-*, a
;;;; metadata reader FS-INFO-*, and the service's methods are FILE-SYSTEM-*.

(defpackage #:eikonal.harness.native.fs
  (:use #:cl #:eikonal.harness.native.service)
  (:export
   ;; the service name, a string rather than a symbol
   #:+fs-service-name+
   ;; a resolved target
   #:fs-target-target-key
   #:fs-target-display-path
   ;; target metadata
   #:fs-info-version
   #:fs-info-type
   #:fs-info-size
   ;; path metadata, without following a final symlink
   #:fs-path-info-version
   #:fs-path-info-type
   #:fs-path-info-size
   ;; one listed child
   #:fs-dir-entry-name
   #:fs-dir-entry-type
   #:fs-dir-entry-target
   #:fs-dir-entry-version
   #:fs-dir-entry-size
   ;; an authoritative observation
   #:fs-observation-owner
   #:fs-observation-kind
   #:fs-observation-version
   ;; a guarded write intent
   #:fs-write-intent-kind
   #:fs-write-intent-version
   ;; a write outcome
   #:fs-write-outcome-operation
   #:fs-write-outcome-version
   #:fs-write-outcome-before
   #:fs-write-outcome-after
   ;; a literal edit
   #:fs-edit-request-old-string
   #:fs-edit-request-new-string
   #:fs-edit-request-replace-all
   #:fs-edit-outcome-version
   #:fs-edit-outcome-before
   #:fs-edit-outcome-after
   ;; the typed error and its closed code set
   #:fs-error
   #:make-fs-error
   #:+fs-not-found-code+
   #:+fs-not-directory-code+
   #:+fs-not-text-code+
   #:+fs-not-regular-file-code+
   #:+fs-too-large-code+
   #:+fs-permission-denied-code+
   #:+fs-sandbox-denied-code+
   #:+fs-io-error-code+
   #:+fs-stale-version-code+
   #:+fs-not-observed-code+
   #:+fs-ambiguous-edit-code+
   #:+fs-edit-not-found-code+
   #:+fs-aborted-code+
   ;; the native service and its primitives
   #:file-system
   #:make-file-system
   #:file-system-disposers
   #:file-system-sandbox-mode
   #:file-system-resolve
   #:file-system-process-path
   #:file-system-process-path-from-host-path
   #:file-system-file-url
   #:file-system-contains
   #:file-system-stat
   #:file-system-lstat
   #:file-system-read-text
   #:file-system-stream-text
   #:file-system-read-bytes
   #:file-system-read-byte-range
   #:file-system-list-dir
   #:file-system-write-text
   #:file-system-edit-text
   #:file-system-delete
   ;; the refusals this module authors itself
   #:fs-vocabulary-error
   #:fs-vocabulary-error-code
   #:fs-error-message-not-non-empty-string-error
   #:fs-error-code-outside-vocabulary-error
   #:fs-error-code-outside-vocabulary-error-count
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation))
