;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.test-support
  (:use #:cl)
  (:export
   #:refusal-of
   #:condition-of
   #:code-of
   #:octets
   #:octet-vector
   #:define-test-runner
   #:signals-p
   #:signalled-with
   #:mount-test-plugin))
