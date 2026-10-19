;;;; package.lisp --- test package
;;;;
;;;; Both source packages are used, not imported from, because a spec reaches the
;;;; seam's own readers and the mechanics layer's helpers side by side.

(defpackage #:eikonal.harness.fs.fs-local/tests
  (:use #:cl #:fiveam #:eikonal.harness.fs.fs-local #:eikonal.harness.fs.fs)
  (:export #:run-tests))
