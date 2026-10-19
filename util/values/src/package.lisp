;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.values
  (:use #:cl)
  (:export
   #:assert-never
   #:json-value
   #:is-json-value
   #:snapshot-json-value
   #:deep-equal-json
   #:deep-freeze
   ;; failure
   #:values-error #:values-error-code
   #:unreachable-variant-error #:unreachable-variant-error-context
   #:unreachable-variant-error-value))
