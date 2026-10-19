;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.session.session-log-export/tests
  (:use #:cl #:fiveam #:eikonal.harness.session.session-log-export)
  (:export #:run-tests #:session-log-export-suite))
