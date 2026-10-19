;;;; package.lisp --- package definition
;;;;
;;;; Port of packages/session/session-format-v0-to-v1.  Upstream this is one npm
;;;; package whose `index.ts' is thirteen lines of `export *' over six runtime
;;;; files plus three explicit re-exports, so there is no `index.lisp' — an
;;;; export list is what a Common Lisp package has instead.
;;;;
;;;; The list below is that entry point's surface, one name per exported upstream
;;;; name.  Two names the module uses internally are deliberately not here:
;;;; `assertReleasedSessionFormatHeader' and `assertReleasedArtifactCoordinates'
;;;; are called by this package's own codec and relationship validator, and the
;;;; original does not re-export them either.
;;;;
;;;; `migration.ts' contributes one exported name, `sessionFormatV0ToV1'; the
;;;; neighbouring class it declares is not exported upstream either.  The file is
;;;; `migration.lisp', and it depends on the codec and the validators, so it is
;;;; the last component of this system.

(defpackage #:eikonal.harness.session.session-format-v0-to-v1
  (:use #:cl)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json
                #:is-json-value)
  (:import-from #:eikonal.harness.util.json
                #:json-null-p
                #:json-stringify)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.session.session-format
                #:session-format-error
                #:session-format-error-message
                #:session-format-unsupported-migration-error
                #:session-format-count
                #:session-format-safe-integer
                #:snapshot-session-format-json
                #:is-session-format-json-object
                #:emit-event
                #:emit-run
                #:define-session-format-migration
                #:make-session-format-migration
                #:make-session-format-migration-stage
                #:make-session-format-event-run
                #:session-format-event-run
                #:session-format-event-run-p
                #:session-format-event-run-run-type
                #:session-format-event-run-first-seq
                #:session-format-event-run-event-count
                #:session-format-event-run-expand
                #:make-session-format-codec
                #:session-format-codec-version
                #:session-format-codec-decode-header
                #:session-format-codec-create-decoder
                #:make-session-format-artifact-decoder
                #:session-format-artifact-decoder-header
                #:session-format-artifact-decoder-header-inherited-event-count
                #:session-format-artifact-decoder-decode-row
                #:session-format-artifact-decoder-finish)
  (:export
   ;; the frozen released-v0 event inventory
   #:define-released-payload-disposition
   #:+released-v0-event-dispositions+
   #:released-v0-event-disposition
   #:+released-v0-event-types+

   ;; the packed Assistant row a released log may carry
   #:is-released-assistant-chunk-run
   #:released-assistant-chunk-run-p
   #:released-assistant-chunk-run-turn
   #:released-assistant-chunk-run-step
   #:released-assistant-chunk-run-last-seq
   #:released-assistant-chunk-run-last-time
   #:released-assistant-chunk-run-stream

   ;; the two released physical codecs
   #:released-v0-session-format-codec
   #:released-v1-session-format-codec

   ;; the adjacent v0-to-v1 migration
   #:session-format-v0-to-v1

   ;; the released logical validators
   #:assert-released-surface-metadata
   #:assert-released-event-payload
   #:assert-released-v1-header
   #:restore-released-v1-artifact
   #:assert-released-payload-semantics
   #:assert-released-artifact-relationships))
