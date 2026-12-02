;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the cache through its own package and the composed services
;;;; through theirs: the session store and log, the projection registry and the
;;;; definition builder, the storage hub and its json backend, the domain form,
;;;; and the json and values seams.  The native service constructor is imported
;;;; by its name, and the compat bridge's mount helpers are imported because the
;;;; fixture is the composition root that states the hosted wiring.
;;;;
;;;; The module's seeded-record vocabulary is imported rather than used wholesale,
;;;; as the sibling native suites keep it: the domain identity, the row schemas,
;;;; and the configuration shape are what the fixture mounts.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.session-projection-cache/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.config
    #:schema-any
    #:schema-array
    #:schema-const
    #:schema-natural
    #:schema-object
    #:schema-string
    #:schema-union)
  (:import-from #:eikonal.harness.native.session-projection-cache
                #:+session-projection-cache-service-name+
                #:+session-projection-cache-inject+
                #:+projection-cache-domain-name+
                #:+projection-cache-domain-version+
                #:+projection-cache-domain-spec+
                #:+checkpoint-record-schema+
                #:+config-schema+
                #:resolve-config
                #:session-projection-cache-service
                #:make-session-projection-cache-service
                #:session-projection-cache-service-disposers
                #:session-projection-cache-cached-snapshot
                #:session-projection-cache-cached-predecessor-title
                #:session-projection-cache-hydrate-prepared
                #:session-projection-cache-write
                #:session-projection-cache-cold-snapshot
                #:session-projection-cache-error)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:listener-capability
                #:native-context-plugin)
  (:import-from #:cordis
                #:context-get
                #:context-logger
                #:context-plugin
                #:fiber-await
                #:fiber-dispose
                #:fiber-state
                #:logger-service-add-exporter
                #:logger-warn
                #:make-context
                #:make-exporter
                #:+log-warn+
                #:message-args)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:+sessions-service-name+
                #:event-data
                #:event-seq
                #:event-type
                #:session-append
                #:session-create
                #:session-events
                #:session-header
                #:session-header-created-at
                #:session-header-cwd
                #:session-header-id
                #:session-header-is-seeded-p
                #:session-header-version
                #:session-id
                #:session-inherited-event-count
                #:session-store
                #:session-store-create
                #:session-store-fork
                #:session-store-get)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.native.storage-protocol
                #:+storage-service-name+)
  (:import-from #:eikonal.harness.native.storage-domain
                #:+storage-domain-service-name+
                #:domain-table
                #:kv-table-get)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-parse)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:export #:run-tests))
