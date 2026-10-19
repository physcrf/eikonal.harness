;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.chunked-list
  (:use #:cl)
  (:export
   #:+chunk-capacity+
   #:chunked-list-values
   #:chunked-list-previous
   #:append-chunked-list
   #:iterate-chunked-list
   #:chunked-list-schema))
