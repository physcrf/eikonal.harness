;;;; package.lisp --- package definition

(defpackage #:dsh.util.chunked-list
  (:use #:cl)
  (:export
   #:+chunk-capacity+
   #:chunked-list-values
   #:chunked-list-previous
   #:append-chunked-list
   #:iterate-chunked-list
   #:chunked-list-schema))
