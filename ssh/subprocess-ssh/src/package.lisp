;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.ssh.subprocess-ssh
  (:use #:cl)
  (:export
   #:remote-environment
   #:remote-outcome
   #:remote-exit-facts))
