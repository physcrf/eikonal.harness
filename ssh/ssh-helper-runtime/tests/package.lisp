;;;; package.lisp --- test package definition

(defpackage #:dsh.ssh.ssh-helper-runtime/tests
  (:use #:cl #:fiveam #:dsh.ssh.ssh-helper-runtime)
  (:export #:run-tests #:helper-runtime-suite))
