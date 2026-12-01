;;;; package.lisp --- package definition
;;;;
;;;; The vocabulary is the original's, translated to Common Lisp data.  A
;;;; TypeScript interface has no runtime presence, so each one is a plist here
;;;; and the accessors below are what a reader uses in place of the original's
;;;; property reads.  The shapes are spelled out in TYPES.LISP's header.
;;;;
;;;; The two branded-id constructors of `types.ts` are not here.  See TYPES.LISP's
;;;; header for why.
;;;;
;;;; Names follow the file that owns them: a target reader is FS-TARGET-*, a
;;;; metadata reader FS-INFO-*, and the service's methods are FILE-SYSTEM-*.

(defpackage #:eikonal.harness.fs.fs
  (:use #:cl)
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
   ;; the service and its primitives
   #:file-system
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
