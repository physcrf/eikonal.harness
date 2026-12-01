;;;; package.lisp --- package definition for the native sandbox filesystem backend
;;;;
;;;; Port of EIKONAL.HARNESS.FS.FS-SANDBOX.  The package is the native port's own,
;;;; and the native service protocol is USEd because SANDBOXED-FILE-SYSTEM is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;;
;;;; The seam is imported, not copied: this backend implements the native
;;;; EIKONAL.HARNESS.NATIVE.FS protocol (the target readers, the typed error, the
;;;; closed sandbox-denied code, and every primitive generic), so a consumer
;;;; written against the native seam calls it with no adapter in between.  The
;;;; legacy spelling of each generic is specialized at the end of INDEX.LISP for
;;;; the same reason NATIVE.FS bridges both ways: a tree row is not swapped yet,
;;;; so a legacy consumer may still hand this object to the legacy generic and
;;;; must reach the same method.
;;;;
;;;; The local backend is imported for exactly one name, VALIDATE-CONFIG.  The
;;;; source's DEFSERVICE subclass inherited LOCAL-FILE-SYSTEM's `Config'
;;;; validator; a native service inherits nothing, so the row's configuration is
;;;; validated by the same function the base backend uses and a bad
;;;; `:diff-basis-max-bytes' is still refused with the same condition.
;;;;
;;;; The sandbox package lends WRITABLE-ROOTS, the shared meaning of
;;;; `workspace-write', and the sandbox policy lends its two readers: the
;;;; deployment default captured at construction and the per-call resolver the
;;;; fence falls back to.  Both arrive as constructor arguments, so no body
;;;; resolves a service through `cordis:context-get'.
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
                #:validate-config)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:writable-roots)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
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
   #:sandboxed-file-system-disposers

   ;; the containment predicate
   #:is-path-under))
