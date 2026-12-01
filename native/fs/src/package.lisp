;;;; package.lisp --- package definition for the native filesystem seam
;;;;
;;;; Port of EIKONAL.HARNESS.FS.FS.  The package is the native port's own, and the
;;;; native service protocol is USEd because FILE-SYSTEM is a DEFINE-SERVICE
;;;; class whose ACTIVATE and DEACTIVATE are specializations.
;;;;
;;;; Two families are imported rather than re-authored, because their identity is
;;;; what makes the transition work:
;;;;
;;;;   +FS-SERVICE-NAME+ is imported, not redefined
;;;;     It is the key a consumer resolves the service by.  The adapter's
;;;;     `:provide' alist maps the native service onto this exact object, so both
;;;;     sides must name one key.  (The source spells the key as a string, not a
;;;;     symbol: EIKONAL.HARNESS.LLM.LLM resolves the string "fs" through its
;;;;     reflection store, which matches by EQUAL.)
;;;;
;;;;   FS-ERROR and its closed code set are imported, not re-authored
;;;;     The legacy providers (FS-LOCAL, FS-SANDBOX) still signal the legacy
;;;;     condition, and native consumers catch it with the name this package
;;;;     exports.  Two packages spelling the same condition would be two classes,
;;;;     and no handler would catch the other one.  Sharing the class and the
;;;;     thirteen string constants keeps every `handler-case' and every code
;;;;     comparison working in both directions.
;;;;
;;;; The vocabulary readers, the observation-owner generic, MAKE-FS-ERROR and the
;;;; refusals in ERRORS.LISP are copied and re-homed: they are plain functions,
;;;; conditions, and generics this package owns.  The protocol generics in
;;;; SERVICE.LISP are copied too, and the bridge at the end of that file
;;;; specializes both the native and the legacy spelling on each other's classes,
;;;; so either package's consumers can call through the object the tree provides.
;;;;
;;;; Names follow the file that owns them: a target reader is FS-TARGET-*, a
;;;; metadata reader FS-INFO-*, and the service's methods are FILE-SYSTEM-*.

(defpackage #:eikonal.harness.native.fs
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.fs.fs
                ;; the key a consumer resolves the service by
                #:+fs-service-name+
                ;; the typed error and its closed code set
                #:fs-error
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
                #:+fs-aborted-code+)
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
