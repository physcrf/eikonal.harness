;;;; package.lisp --- package definition

(defpackage #:dsh.ssh.ssh-helper-runtime
  (:use #:cl)
  (:export
   #:+helper-not-packaged-message+
   #:+ptc-entry-variable+
   #:+runner-entry-variable+
   #:helper-runtime-entry
   #:helper-runtime-consumed-variables))
