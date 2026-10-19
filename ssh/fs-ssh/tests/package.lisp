;;;; package.lisp --- test package definition

(defpackage #:dsh.ssh.fs-ssh/tests
  (:use #:cl #:fiveam #:dsh.ssh.fs-ssh)
  (:export #:run-tests #:fs-ssh-suite))
