;;;; package.lisp --- package definition

(defpackage #:dsh.ssh.subprocess-ssh
  (:use #:cl)
  (:export
   #:remote-environment
   #:remote-outcome
   #:remote-exit-facts))
