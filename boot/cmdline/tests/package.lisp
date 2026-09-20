;;;; package.lisp --- test package definition

(defpackage #:dsh.boot.cmdline/tests
  ;; CORDIS is used alongside the system under test because a test builds the
  ;; context the handoff is published on, and mounts a row that reads it.
  (:use #:cl #:fiveam #:dsh.boot.cmdline #:cordis)
  (:export #:run-tests))
