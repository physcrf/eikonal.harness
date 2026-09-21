;;;; package.lisp --- test package
;;;;
;;;; The source package is used, not imported from: the service is resolved by
;;;; the caller's own symbol, so the test has to reach the same `settings` symbol
;;;; a consumer would.

(defpackage #:dsh.settings.settings/tests
  (:use #:cl #:fiveam #:dsh.settings.settings)
  (:export #:run-tests))
