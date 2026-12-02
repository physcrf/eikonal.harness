;;;; package.lisp --- package definition
;;;;
;;;; The one package this system defines.  It uses the storage hub because the
;;;; names this data form implements and reads — STORAGE-BACKEND, BACKEND-KV,
;;;; KV-OPEN-UNIT, the KV unit operations, the unit-descriptor accessors,
;;;; UNIT-NAME-P, and the hub's own condition classes — are the hub's, and it
;;;; mounts itself on the hub's form table under the hub's one form key.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  The service takes the
;;;; storage hub instance, the row's configuration, and the host's provide and
;;;; diagnostic capabilities as constructor arguments, so no body resolves a
;;;; service through `cordis:context-get' and this package needs no CORDIS import
;;;; at all.
;;;;
;;;; The schema library is not :USEd.  Every schema in this system is built
;;;; at a literal — a record's, a global's, the service config's — so the package
;;;; prefix keeps each one visibly a schema rather than a name of this package.

(defpackage #:eikonal.harness.native.storage-domain
  (:use #:cl
        #:eikonal.harness.native.storage-protocol
        #:eikonal.harness.native.service)
        (:import-from #:eikonal.harness.native.config
          #:schema-default
          #:schema-dict
          #:schema-object
          #:schema-required
          #:schema-resolve
          #:schema-string
          #:schema-validate
          #:validation-error)
  (:import-from #:eikonal.harness.util.json
                #:json-null-p)
  (:export
   ;; the native service, its members, and the name it serves under
   #:storage-domain-service
   #:make-storage-domain-service
   #:storage-domain-service-hub
   #:storage-domain-service-configuration
   #:storage-domain-service-provide
   #:storage-domain-service-emit
   #:storage-domain-service-warn
   #:storage-domain-service-log-error
   #:storage-domain-service-facility
   #:storage-domain-service-disposers
   #:+storage-domain-service-name+
   ;; the configuration shape
   #:+config-schema+
   #:validate-config
   #:resolve-config
   ;; declaring a domain
   #:make-domain-table
   #:domain-table-schema
   #:domain-define
   #:domain-descriptor
   ;; the open domain and its two handles
   #:domain
   #:domain-name
   #:domain-global
   #:domain-global-handle
   #:domain-global-get
   #:domain-global-set
   #:domain-table
   #:kv-table
   #:kv-table-get
   #:kv-table-entries
   #:kv-table-keys
   #:kv-table-size
   #:kv-table-put
   #:kv-table-delete
   #:kv-table-update
   #:domain-close
   ;; the mounted facility
   #:domain-facility
   #:make-domain-facility
   #:domain-facility-open
   #:domain-facility-get
   #:domain-facility-close-all
   ;; the change event
   #:make-domain-changed
   #:domain-changed-domain
   #:domain-changed-table
   #:domain-changed-key
   #:domain-changed-operation
   #:domain-changed-value
   ;; failures
   #:domain-error
   #:domain-error-code
   #:domain-error-cause
   #:domain-already-open-error
   #:domain-already-open-error-name
   #:domain-facet-unsupported-error
   #:domain-facet-unsupported-error-domain
   #:domain-facet-unsupported-error-backend
   #:domain-invalid-record-error
   #:domain-invalid-record-error-domain
   #:domain-invalid-record-error-table
   #:domain-invalid-record-error-key
   #:domain-missing-key-error
   #:domain-missing-key-error-domain
   #:domain-missing-key-error-table
   #:domain-missing-key-error-key
   #:domain-closed-error
   #:domain-closed-error-name
   #:domain-no-global-error
   #:domain-no-global-error-name
   #:domain-no-table-error
   #:domain-no-table-error-domain
   #:domain-no-table-error-table
   #:domain-spec-error
   #:domain-spec-error-name
   #:domain-spec-error-value
   #:domain-name-error
   #:domain-version-error
   #:domain-compatible-versions-error
   #:domain-compatible-versions-error-version
   #:domain-layout-error
   #:domain-invalid-records-error
   #:domain-table-name-error
   #:domain-nullable-global-error))
