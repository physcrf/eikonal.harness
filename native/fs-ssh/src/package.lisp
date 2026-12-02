;;;; package.lisp --- package definition
;;;;
;;;; One package for the module: it owns the condition classes, the structures,
;;;; and every exported key it defines.  A consumer loads this system by its
;;;; native name and reads this package's symbols directly.

(defpackage #:eikonal.harness.native.fs-ssh
  (:use #:cl)
  (:export
   #:+fs-error-codes+
   #:fs-error-code-p
   #:remote-contains-p
   #:validate-sandbox-facts
   #:sandbox-unavailable-text))
