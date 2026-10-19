;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.tool-session-query/tests
  (:use #:cl #:fiveam #:eikonal.harness.experimental.tool-session-query)
  (:export #:run-tests #:tool-session-query-suite))
