;;;; package.lisp --- package definition
;;;;
;;;; One package for the module: it owns the condition classes, the structures,
;;;; and every exported key it defines.  A consumer loads this system by its
;;;; native name and reads this package's symbols directly.

(defpackage #:eikonal.harness.native.ssh-helper-runtime
  (:use #:cl)
  (:export
   #:+helper-not-packaged-message+
   #:+ptc-entry-variable+
   #:+runner-entry-variable+
   #:helper-runtime-entry
   #:helper-runtime-consumed-variables))
