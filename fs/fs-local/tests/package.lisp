;;;; package.lisp --- test package
;;;;
;;;; Both source packages are used, not imported from, because a spec reaches the
;;;; seam's own readers and the mechanics layer's helpers side by side.

(defpackage #:dsh.fs.fs-local/tests
  (:use #:cl #:fiveam #:dsh.fs.fs-local #:dsh.fs.fs)
  (:export #:run-tests))
