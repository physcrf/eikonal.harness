;;;; package.lisp --- test package definition

(defpackage #:dsh.session-query.session-query-sqlite/tests
  (:use #:cl #:fiveam #:dsh.session-query.session-query-sqlite)
  (:export #:run-tests #:sqlite-index-suite))
