;;;; package.lisp --- package definition
;;;;
;;;; The abstract service is named after the service it registers, as the port's
;;;; spill backend and loader are, so `credentials` is both the class and the
;;;; name a context resolves.  A context matches a service by the caller's own
;;;; symbol, so a consumer has to reach this one by importing it rather than by
;;;; writing a symbol of its own.

(defpackage #:eikonal.harness.credentials.credentials
  (:use #:cl)
  (:export
   ;; the reference grammar
   #:credential-ref
   #:credential-ref-name-p
   ;; the record-key grammar
   #:credential-key
   #:parse-credential-key
   #:credential-key-segment-p
   #:credential-key-scope
   #:credential-key-id
   ;; a resolved value
   #:resolved-credential-value
   #:resolved-credential-source
   ;; one stored record
   #:credential-record-kind
   #:api-key-record-key
   #:api-key-record-env
   #:grant-record-payload
   ;; what a configuration surface may see of a reference
   #:credential-info-configured
   #:credential-info-source
   #:credential-info-writable
   ;; what it may see of a record
   #:credential-record-info-configured
   #:credential-record-info-kind
   #:credential-record-info-writable
   #:credential-record-entry-key
   #:credential-record-entry-kind
   ;; the service
   #:credentials
   #:credential-resolve
   #:credential-describe
   #:credential-set
   #:credential-unset
   #:credential-read-record
   #:credential-describe-record
   #:credential-list-records
   #:credential-modify-record
   #:credential-delete-record
   #:credential-notify-updated
   #:credential-notify-record-updated
   ;; failures
   #:credentials-error
   #:credentials-error-code
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation))
