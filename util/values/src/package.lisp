;;;; package.lisp --- package definition

(defpackage #:dsh.util.values
  (:use #:cl)
  (:export
   #:assert-never
   #:json-value
   #:is-json-value
   #:snapshot-json-value
   #:deep-equal-json
   #:deep-freeze))
