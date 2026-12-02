;;;; package.lisp --- package definition
;;;;
;;;; One package for the module: it owns the condition classes, the structures,
;;;; and every exported key it defines.  A consumer loads this system by its
;;;; native name and reads this package's symbols directly.

(defpackage #:eikonal.harness.native.subprocess-ssh
  (:use #:cl)
  (:export
   #:remote-environment
   #:remote-outcome
   #:remote-exit-facts))
