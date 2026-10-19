;;;; package.lisp --- test package definition

(defpackage #:dsh.apps.cli/tests
  (:use #:cl #:fiveam #:dsh.apps.cli)
  (:export #:run-tests #:cli-suite))
