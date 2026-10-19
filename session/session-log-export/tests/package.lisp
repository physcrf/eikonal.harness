;;;; package.lisp --- test package definition

(defpackage #:dsh.session.session-log-export/tests
  (:use #:cl #:fiveam #:dsh.session.session-log-export)
  (:export #:run-tests #:session-log-export-suite))
