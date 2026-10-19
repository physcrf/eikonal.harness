;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.tool-session-query/tests
  (:use #:cl #:fiveam #:dsh.experimental.tool-session-query)
  (:export #:run-tests #:tool-session-query-suite))
