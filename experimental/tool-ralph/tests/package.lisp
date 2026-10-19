;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.tool-ralph/tests
  (:use #:cl #:fiveam #:dsh.experimental.tool-ralph)
  (:export #:run-tests #:ralph-suite))
