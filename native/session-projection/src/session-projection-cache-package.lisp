;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with two source files: `index.ts' carries the
;;;; service and its write-behind path, `spec.ts' the storage domain declaration
;;;; and its record schemas.  A Common Lisp package has no subpath exports, so
;;;; both are exported from here.  What another seam owns is imported rather than
;;;; reached through a package prefix: the session seam the header readers, the
;;;; store, and its service name, the projection seam the checkpoint face and the
;;;; registry, the storage seam the domain facility and its table handles, the
;;;; json seam the wire-object reader and the empty object, and the values seam
;;;; the lossless snapshot.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  The service takes the
;;;; session store, the projection registry, and the domain facility as
;;;; constructor arguments, plus the host's listener and warning capabilities, so
;;;; no body resolves a service through a context lookup and this package
;;;; needs no HOST import at all.

(defpackage #:eikonal.harness.native.session-projection-cache
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-any
    #:schema-boolean
    #:schema-const
    #:schema-dict
    #:schema-min
    #:schema-natural
    #:schema-number
    #:schema-object
    #:schema-step
    #:schema-string
    #:schema-union)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:event-type
                #:session-header
                #:session-header-created-at
                #:session-header-cwd
                #:session-header-id
                #:session-header-is-seeded-p
                #:session-header-version
                #:session-id
                #:session-inherited-event-count
                #:session-store-flush
                #:session-store-get)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-checkpoint
                #:session-projection-registry-hydrate
                #:session-projection-registry-restore
                #:session-projection-registry-view-checkpoint)
  (:import-from #:eikonal.harness.native.storage-domain
                #:+storage-domain-service-name+
                #:domain-close
                #:domain-define
                #:domain-facility-open
                #:domain-table
                #:kv-table-get
                #:kv-table-put
                #:make-domain-table)
  (:export
   ;; protocol constants
   #:+session-projection-cache-service-name+
   #:+session-projection-cache-inject+
   #:+projection-cache-domain-name+
   #:+projection-cache-domain-version+
   #:+projection-cache-domain-spec+

   ;; the record schemas
   #:+checkpoint-row-schema+
   #:+checkpoint-identity-schema+
   #:+checkpoint-record-schema+
   #:session-projection-cache-config
   #:make-session-projection-cache-config
   #:session-projection-cache-config-write-every-events
   #:session-projection-cache-config-write-interval-ms
   #:resolve-configuration

   ;; the native service and its reads
   #:session-projection-cache-service
   #:make-session-projection-cache-service
   #:session-projection-cache-service-store
   #:session-projection-cache-service-projections
   #:session-projection-cache-service-facility
   #:session-projection-cache-service-on
   #:session-projection-cache-service-warn
   #:session-projection-cache-service-configuration
   #:session-projection-cache-cached-snapshot
   #:session-projection-cache-cached-predecessor-title
   #:session-projection-cache-hydrate-prepared
   #:session-projection-cache-write
   #:session-projection-cache-cold-snapshot

   ;; the refusals this module authors itself
   #:session-projection-cache-error
   #:session-projection-cache-error-message))
