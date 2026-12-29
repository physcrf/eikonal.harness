;;;; package.lisp --- package definition
;;;;
;;;; Port of packages/session/session-persistence-jsonl.  Upstream is one npm
;;;; package with three source entry points this phase ports: `format.ts',
;;;; `lease.ts', and `storage.ts'.  A Common Lisp package has an export list
;;;; instead of an `index.ts', so there is no separate entry file: `index.lisp'
;;;; is the backend itself, and the exports it adds are the service's.
;;;;
;;;; The seam is imported rather than used, the way EIKONAL.HARNESS.NATIVE.SESSION-PROJECTION
;;;; imports what it reads from its neighbours: `use' would adopt the whole of
;;;; EIKONAL.HARNESS.NATIVE.SESSION-PERSISTENCE, whose SESSION-HANDLE base class
;;;; the storage handle subclasses explicitly.

(defpackage #:eikonal.harness.native.session-persistence-jsonl
  (:use #:cl)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.native.service
                #:define-service
                #:activate
                #:deactivate
                #:disposable-service-mixin
                #:service-add-disposers
                #:unimplemented-operation-condition
                #:unimplemented-operation-error-object-class
                #:unimplemented-operation-error-operation)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p
                #:json-parse
                #:json-stringify
                #:json-object-p
                #:json-object-field)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p
                #:normalize-path)
  (:import-from #:eikonal.harness.util.redaction
                #:redact-json-value)
  (:import-from #:eikonal.harness.native.llm
                #:make-block-assembler
                #:assembler-push
                #:assembler-blocks
                #:assembler-interrupted-blocks
                #:assembler-usage
                #:assembler-replay-state
                #:expand-assistant-stream)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:+known-session-event-types+
                #:event
                #:session-log-offset
                #:session-id
                #:session-header-id
                #:session-from-restore
                #:make-projection-list)
  (:import-from #:eikonal.harness.session.session-format
                #:session-format-error
                #:session-format-error-message
                #:session-format-unsupported-migration-error
                #:session-format-count
                #:session-format-safe-integer
                #:session-format-log-filename
                #:parse-session-format-log-filename
                #:session-format-catalog-create-restore
                #:session-format-catalog-current-version
                #:session-format-catalog-read-header
                #:session-format-catalog-encode-current-header
                #:session-format-catalog-encode-current-event
                #:session-format-current-encoder-encode-header
                #:session-format-current-encoder-encode-event
                #:session-format-restore-decode-row
                #:session-format-restore-finish)
  (:import-from #:eikonal.harness.session.session-format-catalog
                #:+session-format-catalog+
                #:+current-session-message-projections+)
  (:import-from #:eikonal.harness.session.session-format-v2-to-v3
                #:assert-v3-row-admission)
  (:import-from #:eikonal.harness.session.session-format-v3-to-v4
                #:assert-v4-row-admission
                #:released-v4-session-format-encoder
                #:restore-released-v5-artifact)
  (:import-from #:eikonal.harness.native.session-persistence
                #:session-handle
                #:session-handle-id
                #:session-handle-header
                #:session-handle-inherited-event-count
                #:session-handle-access
                #:session-handle-read
                #:session-handle-append
                #:session-handle-flush
                #:session-handle-close
                #:session-handle-read-result-event-state
                #:session-handle-read-result-events
                #:session-persistence
                #:session-persistence-create
                #:session-persistence-open
                #:session-persistence-flush
                #:session-persistence-stat
                #:session-persistence-list
                #:session-persistence-not-found-error
                #:session-already-exists-error
                #:session-already-owned-error
                #:session-read-only-error
                #:session-handle-closed-error
                #:session-persistence-corruption-error
                #:session-format-unsupported-error
                #:session-format-unsupported-error-message
                #:session-format-unsupported-error-location
                #:session-format-version-refusal
                #:assert-stored-id
                #:materialize-create-header
                #:materialize-append-batch
                #:validate-stored-events
                #:assert-contiguous
                #:session-persistence-revision)
  (:export
   ;; ---------------------------------------------------------------------
   ;; The on-disk format (format.ts)
   ;; ---------------------------------------------------------------------
   #:log-suffix
   #:generation-log-filename
   #:parse-generation-log-filename
   #:assert-supported-jsonl-compression
   #:assert-no-retired-header-fields
   #:to-header-line
   #:encode-segment
   #:project-key
   #:project-dir
   #:session-dir
   #:generation-log-path
   #:log-path
   #:event-line
   #:event-lines

   ;; the incremental log scanner and its one-shot wrapper
   #:make-session-log-scanner
   #:session-log-scanner-p
   #:session-log-scanner-write
   #:session-log-scanner-checkpoint
   #:session-log-scanner-finish
   #:session-log-scan-meta
   #:session-log-scan-inherited-event-count
   #:session-log-scan-events
   #:session-log-scan-committed-bytes
   #:session-log-scan-issue
   #:scan-log

   ;; explicit dsh JSONL import/export (HN1.6.3)
   #:import-dsh-session
   #:export-dsh-session
   #:+dsh-v4-event-types+
   #:dsh-session-export-error
   #:dsh-session-export-error-events

   ;; ---------------------------------------------------------------------
   ;; The Zstandard frame primitives (zstd.ts and its two decoders)
   ;; ---------------------------------------------------------------------
   #:zstd-available-p
   #:zstd-frame-range
   #:zstd-frame-range-p
   #:zstd-frame-range-start
   #:zstd-frame-range-end
   #:zstd-frame-scan
   #:zstd-frame-scan-p
   #:zstd-frame-scan-frames
   #:zstd-frame-scan-torn-start
   #:scan-zstd-frames
   #:compress-zstd-frame
   #:decompress-zstd-frame
   #:decompress-zstd-prefix
   #:zstd-frame-decoder
   #:zstd-frame-decoder-p
   #:make-zstd-frame-decoder
   #:zstd-frame-decoder-decode
   #:zstd-frame-decoder-close

   ;; the single-writer lease (lease.ts)
   #:+lease-filename+
   #:session-write-lease
   #:session-write-lease-p
   #:session-write-lease-acquire
   #:session-write-lease-release

   ;; the storage runtime (storage.ts)
   #:+live-write-batch-max-delay-ms+
   #:jsonl-storage-persist-batch
   #:jsonl-storage-persist-header
   #:jsonl-storage-truncate-torn-tail
   #:jsonl-storage-resolve-current-log
   #:jsonl-storage-read-stored-log
   #:jsonl-storage-has-pending-session
   #:jsonl-storage-acquire-write-lease
   #:jsonl-storage-release-handle
   #:jsonl-session-handle
   #:jsonl-session-handle-p
   #:make-jsonl-session-handle
   #:jsonl-session-handle-enqueue-live
   #:jsonl-session-handle-drain-live
   #:pending-session
   #:pending-session-p
   #:pending-session-header
   #:pending-session-revision
   #:pending-session-inherited-event-count
   #:jsonl-backend-tracker
   #:jsonl-backend-tracker-p
   #:make-jsonl-backend-tracker
   #:jsonl-backend-tracker-register-created
   #:jsonl-backend-tracker-claim-write
   #:jsonl-backend-tracker-release-claim
   #:jsonl-backend-tracker-pending-of
   #:jsonl-backend-tracker-has-pending
   #:jsonl-backend-tracker-pending-entries
   #:jsonl-backend-tracker-materialized
   #:jsonl-backend-tracker-adopt
   #:jsonl-backend-tracker-release
   #:jsonl-backend-tracker-flush-all
   #:jsonl-backend-tracker-install

   ;; the refusals this package authors
   #:jsonl-error
   #:jsonl-error-code
   #:jsonl-error-message
   #:retired-header-field-error
   #:header-line-cut-error
   #:header-line-cut-error-seeded
   #:header-line-cut-error-cut
   #:empty-path-error
   #:empty-path-error-subject
   #:header-less-log-error
   #:session-log-corruption-error
   #:session-log-corruption-error-message
   #:session-log-corruption-error-cause
   #:scanner-finished-error
   #:committed-event-error
   #:committed-event-error-message
   #:committed-event-error-cause
   #:session-log-shrunk-error
   #:session-log-shrunk-error-session-id
   #:session-log-shrunk-error-observed
   #:session-log-shrunk-error-stored
   #:zstd-unsupported-error
   #:zstd-unsupported-error-value
   #:zstd-unsupported-error-reason
   #:zstd-frame-scan-error
   #:zstd-frame-scan-error-reason
   #:zstd-frame-scan-error-offset
   #:zstd-empty-log-error
   #:zstd-header-frame-error
   #:zstd-torn-record-error
   #:zstd-frame-decode-error
   #:zstd-frame-decode-error-offset
   #:zstd-frame-decode-error-cause
   #:zstd-decoder-error
   #:zstd-decoder-error-reason
   #:zstd-runtime-error
   #:zstd-torn-prefix-degraded
   #:zstd-torn-prefix-degraded-code
   #:zstd-torn-prefix-degraded-offset
   #:zstd-torn-prefix-degraded-cause
   #:jsonl-unimplemented-operation-error
   #:jsonl-unimplemented-operation-error-object-class
   #:jsonl-unimplemented-operation-error-operation
   #:jsonl-aggregate-error
   #:jsonl-aggregate-error-message
   #:jsonl-aggregate-error-errors

   ;; ---------------------------------------------------------------------
   ;; The generation layer (generation.ts)
   ;; ---------------------------------------------------------------------
   #:make-jsonl-generation-format
   #:jsonl-generation-format-p
   #:jsonl-generation-format-current-version
   #:jsonl-generation-format-create-restore
   #:jsonl-generation-format-encode-header
   #:jsonl-generation-format-encode-event
   #:jsonl-generation-format-unsupported-migration-error-p
   #:read-stable-jsonl-file
   #:prepare-jsonl-migration
   #:jsonl-prepared-migration
   #:jsonl-prepared-migration-p
   #:jsonl-prepared-migration-artifact
   #:jsonl-prepared-migration-source-identity
   #:jsonl-migration-publish
   #:verify-jsonl-current-generation
   #:jsonl-directory-entry-type
   #:jsonl-filesystem-error-p

   ;; the synchronous verifier (migration-verifier.ts)
   #:verify-current-generation-in-worker

   ;; the native service (index.ts)
   #:jsonl-session-persistence
   #:make-jsonl-session-persistence
   #:jsonl-session-persistence-p
   #:jsonl-session-persistence-configuration
   #:jsonl-session-persistence-context
   #:jsonl-session-persistence-root
   #:jsonl-session-persistence-compression
   #:jsonl-session-persistence-config
   #:make-jsonl-session-persistence-config
   #:jsonl-session-persistence-config-root
   #:jsonl-session-persistence-config-compression

   ;; the refusals phase B adds
   #:jsonl-generation-error
   #:jsonl-generation-source-changed-error
   #:jsonl-generation-source-changed-error-path
   #:jsonl-generation-unsupported-migration-error
   #:jsonl-generation-unsupported-migration-error-from-version
   #:jsonl-generation-unsupported-migration-error-reason
   #:jsonl-generation-target-conflict-error
   #:jsonl-generation-target-conflict-error-path
   #:jsonl-generation-target-conflict-error-reason
   #:jsonl-backend-error
   #:jsonl-filesystem-error
   #:jsonl-filesystem-error-errno
   #:jsonl-filesystem-error-path

   ;; the append boundary's recoverable refusals (P4)
   #:retry-append
   #:abort-append
   #:jsonl-append-failed-error
   #:jsonl-append-failed-error-operation
   #:jsonl-append-failed-error-path
   #:jsonl-append-failed-error-session-id
   #:jsonl-append-failed-error-errno
   #:jsonl-append-failed-error-cause
   #:jsonl-disk-full-error
   #:jsonl-append-aborted-error
   #:jsonl-append-aborted-error-cause))
