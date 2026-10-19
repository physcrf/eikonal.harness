;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.session-query.session-query-sqlite/tests
  (:use #:cl #:fiveam #:eikonal.harness.session-query.session-query-sqlite)
  (:export #:run-tests #:sqlite-index-suite))
