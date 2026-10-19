;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.ssh.fs-ssh/tests
  (:use #:cl #:fiveam #:eikonal.harness.ssh.fs-ssh)
  (:export #:run-tests #:fs-ssh-suite))
