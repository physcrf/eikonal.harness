;;;; package.lisp --- package definition

(defpackage #:dsh.util.test-support
  (:use #:cl)
  (:export
   #:refusal-of
   #:condition-of
   #:code-of
   #:octets
   #:octet-vector
   #:define-test-runner))
