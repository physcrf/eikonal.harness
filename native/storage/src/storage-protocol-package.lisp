;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.native.storage-protocol
  (:use #:cl)
  (:export
   ;; the hub, its service name, and its facilities
   #:+storage-service-name+
   #:storage
   #:storage-backend-service-key
   #:storage-backend-registry
   #:storage-mount-form
   #:storage-form
   #:storage-domain
   ;; the named-backend registry
   #:backend-registry
   #:make-backend-registry
   #:backend-registry-register
   #:backend-registry-get
   #:backend-registry-names
   ;; the backend-facing vocabulary
   #:storage-backend
   #:backend-close
   #:backend-kv
   #:kv-facet
   #:kv-open-unit
   #:kv-unit
   #:unit-load-all
   #:unit-put-record
   #:unit-delete-record
   #:unit-backup-record
   #:unit-set-global
   #:unit-close
   ;; the KV unit descriptor
   #:unit-descriptor-name
   #:unit-descriptor-version
   #:unit-descriptor-tables
   #:unit-descriptor-has-global
   #:unit-descriptor-layout
   #:unit-descriptor-compatible-versions
   #:unit-name-p
   ;; failure
   #:storage-error
   #:storage-error-code
   #:storage-error-cause
   #:duplicate-backend-error
   #:duplicate-backend-error-name
   #:backend-not-found-error
   #:backend-not-found-error-name
   #:backend-not-found-error-registered
   #:duplicate-mount-error
   #:duplicate-mount-error-name
   #:form-not-mounted-error
   #:form-not-mounted-error-name
   #:version-mismatch-error
   #:version-mismatch-error-name
   #:version-mismatch-error-expected-version
   #:version-mismatch-error-stored-version
   #:malformed-medium-error
   #:malformed-medium-error-name
   #:closed-error))
