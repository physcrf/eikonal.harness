;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.closed-set
  (:use #:cl)
  (:export
   #:define-closed-set
   #:define-closed-dispatch
   #:closed-set-error
   #:closed-set-error-message
   #:closed-set-error-value))
