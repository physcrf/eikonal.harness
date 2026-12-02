;;;; package.lisp --- package definition
;;;;
;;;; The native home of the credential-reference seam, and the retirement of the
;;;; legacy package.  The abstract service is named after the key it is provided
;;;; under, as the port's spill backend and loader are, so `credentials` is both
;;;; the class and the symbol a consumer resolves.  The service-name constant is
;;;; authored here: a tree matches a service by the caller's own symbol, and the
;;;; adapter's `:provide' alist maps the native service's keyword name onto it.
;;;;
;;;; The native service protocol is USEd because this module defines the seam's
;;;; abstract service and its lifecycle.  CORDIS stays a system dependency, not a
;;;; USE: the committed-change notification still dispatches through the host's
;;;; Cordis event bus, because that is where consumers register their observers.

(defpackage #:eikonal.harness.native.credentials
  (:use #:cl #:eikonal.harness.native.service)
  (:export
   ;; the key a consumer resolves the seam by
   #:+credentials-service-name+

   ;; the abstract native service, its constructor, and its lifecycle state
   #:credentials
   #:make-credentials
   #:credentials-context
   #:credentials-disposers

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
