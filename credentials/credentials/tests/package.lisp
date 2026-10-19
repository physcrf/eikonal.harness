;;;; package.lisp --- test package
;;;;
;;;; The source package is used, not imported from: the service is resolved by
;;;; the caller's own symbol, so the test has to reach the same `credentials`
;;;; symbol a consumer would.

(defpackage #:eikonal.harness.credentials.credentials/tests
  (:use #:cl #:fiveam #:eikonal.harness.credentials.credentials)
  (:export #:run-tests))
