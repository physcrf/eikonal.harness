;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.launch-environment
  (:use #:cl)
  (:export
   #:+source-order+
   #:+dsh-launch-environment-key+
   #:launch-environment
   #:launch-environment-entry
   #:launch-environment-entry-value
   #:launch-environment-entry-source
   #:launch-environment-entry-path
   #:create-launch-environment-snapshot
   #:launch-environment-get
   #:launch-environment-get-from
   #:launch-environment-of
   #:launched-through-ssh))
