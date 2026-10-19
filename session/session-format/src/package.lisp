;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; runtime entry point: `index.ts' is nine lines of `export *' over the seven
;;;; files this port keeps, so there is no second package to make and no
;;;; index.lisp — an export list is what a Common Lisp package has instead.
;;;;
;;;; The empty object is imported rather than used, the way
;;;; EIKONAL.HARNESS.SESSION.SESSION-PROJECTION imports what it reads from its neighbours:
;;;; this module's object test is EIKONAL.HARNESS.UTIL.JSON's, and `use' would adopt the
;;;; whole of that package to get one keyword and one predicate.

(defpackage #:eikonal.harness.session.session-format
  (:use #:cl)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value
                #:deep-freeze)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-p)
  (:export
   ;; the two failures
   #:session-format-error
   #:session-format-error-message
   #:session-format-error-cause
   #:session-format-unsupported-migration-error

   ;; the lossless JSON checks and the header snapshot
   #:is-session-format-json-object
   #:session-format-count
   #:session-format-safe-integer
   #:session-format-version
   #:inspect-session-format-version
   #:snapshot-session-format-json
   #:snapshot-session-format-header

   ;; the canonical log basename
   #:session-format-log-filename
   #:parse-session-format-log-filename

   ;; the sink protocol a migration context answers
   #:emit-event
   #:emit-run

   ;; a codec-owned compact run
   #:make-session-format-event-run
   #:session-format-event-run-p
   #:session-format-event-run-run-type
   #:session-format-event-run-first-seq
   #:session-format-event-run-event-count
   #:session-format-event-run-expand

   ;; one adjacent migration declaration
   #:make-session-format-migration
   #:session-format-migration-p
   #:session-format-migration-name
   #:session-format-migration-from-version
   #:session-format-migration-to-version
   #:session-format-migration-migrate-header
   #:session-format-migration-create-stage
   #:session-format-migration-validate-target-header
   #:define-session-format-migration

   ;; one stateful adjacent stage
   #:make-session-format-migration-stage
   #:session-format-migration-stage-p
   #:session-format-migration-stage-header-inherited-event-count
   #:session-format-migration-stage-transform-event
   #:session-format-migration-stage-transform-run
   #:session-format-migration-stage-finish

   ;; one physical codec and its row decoder
   #:make-session-format-codec
   #:session-format-codec-p
   #:session-format-codec-version
   #:session-format-codec-decode-header
   #:session-format-codec-create-decoder
   #:make-session-format-artifact-decoder
   #:session-format-artifact-decoder-p
   #:session-format-artifact-decoder-header
   #:session-format-artifact-decoder-header-inherited-event-count
   #:session-format-artifact-decoder-decode-row
   #:session-format-artifact-decoder-finish
   #:make-session-format-current-encoder
   #:session-format-current-encoder-p
   #:session-format-current-encoder-encode-header
   #:session-format-current-encoder-encode-event

   ;; the compiled chain and its stream
   #:create-session-format-chain
   #:session-format-chain-p
   #:session-format-chain-current-version
   #:session-format-chain-migrate-header
   #:session-format-chain-create-stream
   #:session-format-migration-stream-p
   #:session-format-migration-stream-header
   #:session-format-migration-stream-finish

   ;; the physical dispatch catalog and its restore
   #:create-session-format-catalog
   #:session-format-catalog-p
   #:session-format-catalog-current-version
   #:session-format-catalog-read-header
   #:session-format-catalog-create-restore
   #:session-format-catalog-encode-current-header
   #:session-format-catalog-encode-current-event
   #:session-format-restore-p
   #:session-format-restore-header
   #:session-format-restore-decode-row
   #:session-format-restore-finish

   ;; the collector a restore ends in
   #:make-session-format-event-collector
   #:session-format-event-collector-p
   #:session-format-event-collector-values))
