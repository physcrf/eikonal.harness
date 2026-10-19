;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.agent-team/tests
  (:use #:cl #:fiveam #:dsh.experimental.agent-team)
  (:export #:run-tests #:agent-team-suite))
