;;;; package.lisp --- test package
;;;;
;;;; The source package is used, not imported from: the service is resolved by
;;;; the caller's own symbol, so the test has to reach the same `fs` name a
;;;; consumer would.

(defpackage #:eikonal.harness.fs.fs/tests
  (:use #:cl #:fiveam #:eikonal.harness.fs.fs)
  (:export #:run-tests))
