;;;; package.lisp --- test package definition
;;;;
;;;; The native seam and the native provider are USEd, because a spec reaches the
;;;; protocol generics and the backend's helpers side by side.  The local
;;;; backend is USEd for the filesystem mechanics the suite builds its real tree
;;;; with (and for DIRECTORY-ENTRY-NAMES, whose removal walk is the local
;;;; backend's).  The sandbox policy service and the projection registry it
;;;; requires are reached through the framework's own context API and the compat
;;;; adapter, exactly as a consumer would see them.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.fs-sandbox/tests
  (:use #:cl
        #:fiveam
        #:eikonal.harness.native.fs-sandbox
        #:eikonal.harness.native.fs
        #:eikonal.harness.native.fs-local)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-fiber
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:canonical-path
                #:writable-roots)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+)
  (:export #:run-tests))
