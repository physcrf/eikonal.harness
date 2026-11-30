;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `index.ts' carries the sandbox-enforcing backend and
;;;; `containment.ts' the path-containment predicate it delegates to.  A Common
;;;; Lisp package has no subpath exports, so everything the module publishes is
;;;; exported from here.
;;;;
;;;; The seam this backend implements, the local backend it extends, and the two
;;;; sandbox services it reads are imported rather than `:use'd — a handful of
;;;; names is not a vocabulary to adopt wholesale — the reading
;;;; EIKONAL.HARNESS.FS.FS-LOCAL and EIKONAL.HARNESS.CORE.TOOLS already take.  `CORDIS' stays qualified:
;;;; what the plugin reaches for is the framework itself.

(defpackage #:eikonal.harness.fs.fs-sandbox
  (:use #:cl)
  (:import-from #:eikonal.harness.fs.fs
                #:fs-error
                #:make-fs-error
                #:+fs-sandbox-denied-code+
                #:fs-target-target-key
                #:fs-target-display-path
                #:file-system-resolve
                #:file-system-write-text
                #:file-system-edit-text
                #:file-system-delete
                #:file-system-sandbox-mode)
  (:import-from #:eikonal.harness.fs.fs-local
                #:local-file-system)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:writable-roots)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy-default-mode
                #:sandbox-policy-resolve)
  (:export
   ;; the backend, registered under the base class's `fs` name
   #:sandboxed-file-system
   #:sandboxed-file-system-default-mode

   ;; the containment predicate
   #:is-path-under))
