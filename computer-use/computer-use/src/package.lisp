;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.computer-use.computer-use
  (:use #:cl)
  (:export
   #:computer-use-registry
   #:make-computer-use-registry
   #:computer-use-provider-name
   #:computer-use-provider-name-of
   #:register-computer-use-provider))
