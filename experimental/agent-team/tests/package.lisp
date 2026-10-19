;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.agent-team/tests
  (:use #:cl #:fiveam #:eikonal.harness.experimental.agent-team)
  (:export #:run-tests #:agent-team-suite))
