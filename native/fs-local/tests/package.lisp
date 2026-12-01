;;;; package.lisp --- test package
;;;;
;;;; Both native packages are used, not imported from, because a spec reaches the
;;;; seam's own readers and the mechanics layer's helpers side by side.  The
;;;; backend is a native service, so a fixture mounts it through the compat
;;;; adapter and reads it back with NATIVE.COMPAT:HOST-SERVICE, the route a
;;;; production consumer takes.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.fs-local/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.fs-local
        #:eikonal.harness.native.fs)
  (:export #:run-tests))
