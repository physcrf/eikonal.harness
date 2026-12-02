;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.session-query-sqlite/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.session-query-sqlite)
  (:export #:run-tests #:sqlite-index-suite))
