;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.ssh.ssh-helper-runtime/tests
  (:use #:cl #:fiveam #:eikonal.harness.ssh.ssh-helper-runtime)
  (:export #:run-tests #:helper-runtime-suite))
