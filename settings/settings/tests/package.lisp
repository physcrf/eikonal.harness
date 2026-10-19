;;;; package.lisp --- test package
;;;;
;;;; The source package is used, not imported from: the service is resolved by
;;;; the caller's own symbol, so the test has to reach the same `settings` symbol
;;;; a consumer would.

(defpackage #:eikonal.harness.settings.settings/tests
  (:use #:cl #:fiveam #:eikonal.harness.settings.settings)
  (:export #:run-tests))
