;;;; package.lisp --- test package definition

(defpackage #:cordis-logger-console/tests
  ;; CORDIS is used alongside the system under test because a test builds the
  ;; messages and reads the exporter's registration itself.
  (:use #:cl #:fiveam #:cordis-logger-console #:cordis)
  (:export #:run-tests))
