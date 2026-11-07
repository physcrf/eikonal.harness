;;;; package.lisp --- package definition
;;;;
;;;; The one package this system defines.  It uses the storage hub because the
;;;; names this data form implements and reads — STORAGE-BACKEND, BACKEND-KV,
;;;; KV-OPEN-UNIT, the KV unit operations, the unit-descriptor accessors,
;;;; UNIT-NAME-P, and the hub's own condition classes — are the hub's, and it
;;;; mounts itself on the hub's form table under the hub's one form key.
;;;;
;;;; The schemastery library is not :USEd.  Every schema in this system is built
;;;; at a literal — a record's, a global's, the plugin config's — so the package
;;;; prefix keeps each one visibly a schema rather than a name of this package.

(defpackage #:eikonal.harness.storage.storage-domain
  (:use #:cl #:eikonal.harness.storage.storage)
  (:import-from #:eikonal.harness.util.json
                #:json-null-p)
  (:export
   ;; the plugin a configuration row loads, and the name it serves under
   #:storage-domain-plugin
   #:+storage-domain-service-name+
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
