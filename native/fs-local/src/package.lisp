;;;; package.lisp --- package definition
;;;;
;;;; P3 migration of EIKONAL.HARNESS.FS.FS-LOCAL.  The names of the seam this
;;;; backend implements are imported from EIKONAL.HARNESS.NATIVE.FS rather than
;;;; package-prefixed, because a method's generic function and a condition's
;;;; class are written far more often than a reader is; everything else is
;;;; reached with its own package prefix, the way EIKONAL.HARNESS.LLM.LLM-DEEPSEEK reaches
;;;; its dependencies.
;;;;;
;;;; FSIO.LISP is Cordis-free mechanics and INDEX.LISP is the service, which is
;;;; why the package holds both: the original splits them into `fsio.ts' and
;;;; `index.ts' and the split is mirrored in the file names, not in two packages.
;;;;
;;;; `win32.ts' is not ported; see FSIO.LISP's header.
;;;;
;;;; The native service protocol is USEd because LOCAL-FILE-SYSTEM is a plain
;;;; native service class — a CLOS subclass of the native seam's FILE-SYSTEM, and
;;;; therefore of NATIVE.SERVICE — whose ACTIVATE and DEACTIVATE are inherited
;;;; from the seam.  It is deliberately not a `cordis:service'.
;;;;
;;;; The seam is imported, not copied: this backend implements the native
;;;; EIKONAL.HARNESS.NATIVE.FS protocol directly, so a consumer calls the same
;;;; generics it calls on any provider.  The protocol package owns the condition,
;;;; the closed code set, and every generic; no legacy spelling remains.

(defpackage #:eikonal.harness.native.fs-local
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-default
    #:schema-number
    #:schema-object
    #:schema-string
    #:schema-validate)
  (:import-from #:eikonal.harness.native.fs
                #:file-system
                #:fs-error
                #:make-fs-error
                #:+fs-not-found-code+
                #:+fs-not-directory-code+
                #:+fs-not-text-code+
                #:+fs-not-regular-file-code+
                #:+fs-too-large-code+
                #:+fs-permission-denied-code+
                #:+fs-io-error-code+
                #:+fs-stale-version-code+
                #:+fs-not-observed-code+
                #:+fs-ambiguous-edit-code+
                #:+fs-edit-not-found-code+
                #:+fs-aborted-code+
                #:fs-target-target-key
                #:fs-target-display-path
                #:fs-write-intent-kind
                #:fs-write-intent-version
                #:fs-edit-request-old-string
                #:fs-edit-request-new-string
                #:fs-edit-request-replace-all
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
                #:file-system-delete)
  (:export
   ;; the backend, a native service constructible with an explicit :NAME
   #:local-file-system
   #:make-local-file-system
   #:local-file-system-configuration
   #:local-file-system-internals
   #:+config-schema+
   #:validate-config
   #:+default-diff-basis-max-bytes+
   #:+max-diff-basis-bytes+
   ;; path resolution and display spelling
   #:local-display-path
   #:resolve-local-target
   #:local-target-display-path
   #:local-target-target-key
   ;; metadata
   #:probe
   #:probe-no-follow
   #:path-info-version
   #:path-info-mode
   #:path-info-type
   #:path-info-size
   ;; listing
   #:directory-entry-names
   #:list-directory
   #:local-dir-entry-name
   #:local-dir-entry-type
   #:local-dir-entry-target
   #:local-dir-entry-version
   #:local-dir-entry-size
   ;; reading
   #:read-whole-text
   #:read-whole-bytes
   #:read-byte-window
   #:stream-whole-text
   ;; writing
   #:make-fsio-internals
   #:write-file-atomic
   ;; editing
   #:read-for-edit
   #:read-text-for-diff
   #:apply-literal-edit
   #:normalize-line-endings
   #:restore-line-endings
   ;; the refusals this backend authors itself
   #:fs-local-error
   #:fs-local-error-code
   #:invalid-diff-basis-max-bytes-error
   #:invalid-diff-basis-max-bytes-error-max-bytes))
