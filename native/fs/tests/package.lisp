;;;; package.lisp --- test package
;;;;
;;;; The source package is used, not imported from: the service is resolved by
;;;; the caller's own symbol, so the test has to reach the same `fs` name a
;;;; consumer would.

(defpackage #:eikonal.harness.native.fs/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.fs)
  (:export #:run-tests))
