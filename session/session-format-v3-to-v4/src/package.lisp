;;;; package.lisp --- package definition
;;;;
;;;; Port of packages/session/session-format-v3-to-v4.  Upstream this is one npm
;;;; package whose `index.ts' re-exports the released-v3 reader, the V4 codec and
;;;; target validators, and the adjacent migration.  This port is landing the
;;;; package's row-level conversions first; the assembly (migration, codec,
;;;; catalog completion) follows in the same package, so the export list below
;;;; grows with it instead of being stated once for a surface that does not exist
;;;; yet.  The system also hosts the native v4-to-v5 edge and the catalog after
;;;; upstream stopped at v4; see docs/session-format.md.

(defpackage #:eikonal.harness.session.session-format-v3-to-v4
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-p)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.session.session-format-v1-to-v2
                #:released-v2-session-format-codec
                #:released-v2-session-format-encoder)
  (:import-from #:eikonal.harness.session.session-format-v2-to-v3
                #:assert-released-v3-header)
  (:import-from #:eikonal.harness.session.session-format
                #:define-session-format-migration
                #:emit-event
                #:make-session-format-migration
                #:make-session-format-migration-stage
                #:session-format-event-run-expand
                #:make-session-format-codec
                #:make-session-format-artifact-decoder
                #:make-session-format-current-encoder
                #:session-format-codec-decode-header
                #:session-format-codec-create-decoder
                #:session-format-artifact-decoder-header
                #:session-format-artifact-decoder-header-inherited-event-count
                #:session-format-artifact-decoder-decode-row
                #:session-format-artifact-decoder-finish
                #:session-format-current-encoder-encode-header
                #:session-format-current-encoder-encode-event
                #:session-format-error
                #:session-format-unsupported-migration-error
                #:session-format-count
                #:is-session-format-json-object)
  (:export
   ;; declared message traversal
   #:map-event-messages
   ;; released V3 source conversion
   #:rewrite-plugin-source
   #:rewrite-v3-message-source
   ;; released V3 content conversion
   #:migrate-v3-content
   #:migrate-v3-event-content
   ;; released V3 vocabulary and opaque namespacing
   #:+released-v3-event-types+
   #:namespace-v3-opaque-event
   ;; reference remapping
   #:remap-v3-references
   ;; fork-generated results
   #:assert-v4-fork-result
   ;; child catalog evidence
   #:catalog-fact
   #:child-catalog-source
   #:child-catalog-fact
   #:child-catalog-subject
   #:historical-child-catalog-source
   ;; lifecycle relationships
   #:assert-v4-lifecycle-relationships
   ;; native V4 header, artifact, and delivery admission
   #:assert-released-v4-header
   #:restore-released-v4-artifact
   #:validate-delivery-accepted
   #:assert-released-v4-relationships
   ;; the adjacent migration
   #:released-v4-session-format-codec
   #:released-v4-session-format-encoder
   #:assert-v4-row-admission
   #:session-format-v3-to-v4
   #:create-session-format-v3-to-v4
   #:migrate-v3-header
   ;; the native v4-to-v5 edge
   #:released-v5-session-format-codec
   #:released-v5-session-format-encoder
   #:assert-released-v5-header
   #:restore-released-v5-artifact
   #:assert-released-v5-relationships
   #:session-format-v4-to-v5
   #:migrate-v4-header
   ;; first-class tool-role messages
   #:lift-tool-result
   #:assert-v4-tool-result-message
   ;; native V4 admission
   #:assert-v4-message-sources
   #:assert-v4-source-row-admission
   #:assert-v4-system-message-fields
   #:assert-v4-retired-syntax
   #:assert-v4-developer-data))
