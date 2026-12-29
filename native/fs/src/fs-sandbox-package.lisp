;;;; package.lisp --- package definition for the native sandbox filesystem backend
;;;;
;;;; Port of EIKONAL.HARNESS.FS.FS-SANDBOX.  The package is the native port's own,
;;;; and the native service protocol is USEd because SANDBOXED-FILE-SYSTEM is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;;
;;;; The seam is imported, not copied: this backend implements the native
;;;; EIKONAL.HARNESS.NATIVE.FS protocol (the target readers, the typed error, the
;;;; closed sandbox-denied code, and every primitive generic), so a consumer
;;;; written against the native seam calls it with no adapter in between.
;;;;
;;;; The local backend is imported for the config maker, the explicit-cwd reader,
;;;; and the resolver.  The source's DEFSERVICE subclass inherited
;;;; LOCAL-FILE-SYSTEM's `Config'; a native service inherits nothing, so the row's
;;;; configuration object is built and resolved by the same functions the base
;;;; backend uses and a bad `:diff-basis-max-bytes' is still refused with the
;;;; same condition.
;;;;
;;;; The sandbox package lends WRITABLE-ROOTS, the shared meaning of
;;;; `workspace-write', and the sandbox policy lends its two readers: the
;;;; deployment default captured at construction and the per-call resolver the
;;;; fence falls back to.  Both arrive as constructor arguments, so no body
;;;; resolves a service through a context lookup.
;;;;
;;;; SBCL's POSIX layer is required here because the containment walk lstats and
;;;; stats ancestors, the same dependency the containment source states.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.fs-sandbox
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.fs
                ;; the key a consumer resolves the service by
                #:+fs-service-name+
                ;; the typed denial and its closed code
                #:fs-error
                #:make-fs-error
                #:+fs-sandbox-denied-code+
                ;; a resolved target
                #:fs-target-target-key
                #:fs-target-display-path
                ;; the native provider protocol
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
                #:file-system-delete)
  (:import-from #:eikonal.harness.native.fs-local
                #:make-local-file-system-config
                #:local-file-system-config-cwd
                #:resolve-configuration)
  (:import-from #:eikonal.harness.native.sandbox
                #:writable-roots)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:sandbox-policy-default-mode
                #:sandbox-policy-resolve)
  (:export
   ;; the native service a configuration row mounts
   #:sandboxed-file-system
   #:make-sandboxed-file-system
   #:sandboxed-file-system-base
   #:sandboxed-file-system-policy
   #:sandboxed-file-system-configuration
   #:sandboxed-file-system-default-mode

   ;; the containment predicate
   #:is-path-under))
